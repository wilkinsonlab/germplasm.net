require 'date'
require 'json'
require_relative '../gbif/client'
require_relative '../inaturalist/client'
require_relative '../core/ldp_store'
require_relative 'bank_collections'
require_relative 'chart'
require_relative 'records'
require_relative 'record_set'
require_relative 'publication'
require_relative 'summary'

module GermplasmBankUtilities
  # The work behind the collection_timing tool ({Tools::CollectionTiming}):
  # when to go and collect a plant species in an area. Moved from the
  # FLAIR-GG VP (lib/mcp_tools/collection_timing.rb, 0.4.9); it now reaches
  # the banks through the VP's public service discovery and saves its files
  # in this server's own LDP folder.
  #
  # Puts side by side, month by month: the FLAIR-GG banks' own collecting
  # dates (when germplasm, usually seed, was actually collected there),
  # iNaturalist observations (all, and those tagged flowering or fruiting),
  # and GBIF herbarium specimens, seed/living samples and other
  # observations. Asked for by Santiago (BGV curator) to plan seed-collecting
  # trips; see the CHANGELOG for the data checks behind the design.
  #
  # Each source stays a separate row, never blended into one number: they
  # measure different things (a flowering photo is not ripe seed), and the
  # curator weighs them. Thin areas are widened (province -> autonomous
  # community -> Spain) as extra, labelled blocks. A chart URL is returned
  # (see {Chart}).
  class TimingQuery
    MAX_PLACES = 5
    THIN = 30
    DEFAULT_RECENT_DAYS = 30
    MAX_GEOCODED_SITES = 400
    GEOCODE_THREADS = 8
    GBIF_RECORD_CAP = 1000 # per area
    INAT_RECORD_CAP = 600 # per area; iNaturalist asks for about one request a second

    # @param arguments [Hash] see the tool's parameters
    # @raise [ArgumentError] on missing or invalid input
    def initialize(arguments, inaturalist: Inaturalist::Client.new, gbif: Gbif::Client.new, today: Date.today)
      @species = arguments['species_name'].to_s.strip.squeeze(' ')
      raise ArgumentError, 'species_name is required' if @species.empty?

      BankCollections.query_for(@species) # validates the name
      @places = Array(arguments['places']).map { |p| p.to_s.strip }.reject(&:empty?)
      @point = point_from(arguments)
      check_area_input
      @recent_days = (arguments['recent_days'] || DEFAULT_RECENT_DAYS).to_i.clamp(1, 365)
      @inat = inaturalist
      @gbif = gbif
      @today = today
    end

    def run
      started = Time.now.utc
      @records = RecordSet.new
      taxa = { inaturalist: capture { @inat.taxon(@species) }, gbif: capture { @gbif.taxon(@species) } }
      requested, unknown = resolve_areas
      areas = requested + wider_areas(requested, taxa[:gbif])
      inat_thread = Thread.new { inaturalist_rows(areas, requested, taxa[:inaturalist]) }
      bank_thread = Thread.new { bank_rows(areas) }
      gbif_rows = gbif_rows(areas, taxa[:gbif])
      inat_rows, recent = inat_thread.value
      banks = bank_thread.value
      answer = result(taxa, areas, unknown, gbif_rows, inat_rows, recent, banks)
      answer[:records] = publish(answer, taxa, areas, banks[:providers], started)
      key = answer[:records][:key]
      answer[:summary] << notebook_line(key) if key
      answer
    end

    # The key, and where the files are, so a notebook can load them.
    def notebook_line(key)
      "Notebook key: #{key} (the records, answer and nanopub are #{key}.csv, #{key}.json and #{key}.trig " \
        "in #{LdpStore.folder_url})."
    end

    private

    def point_from(arguments)
      values = arguments.values_at('latitude', 'longitude', 'radius_km')
      return nil if values.all?(&:nil?)
      raise ArgumentError, 'latitude, longitude and radius_km must all be given' if values.any?(&:nil?)

      lat, lng, radius = values.map(&:to_f)
      check_point(lat, lng, radius)
      { lat: lat, lng: lng, radius: radius }
    end

    def check_point(lat, lng, radius)
      return if lat.between?(-90, 90) && lng.between?(-180, 180) && radius.between?(1, 200)

      raise ArgumentError, 'latitude/longitude out of range, or radius_km not between 1 and 200'
    end

    # Places and a circle may be given together: the circle is then one
    # more area to compare (Mark, 2026-12-24, so a form filled in with every
    # example works as it stands).
    def check_area_input
      raise ArgumentError, "at most #{MAX_PLACES} places per call" if @places.size > MAX_PLACES
      return if @places.any? || @point

      raise ArgumentError, 'give places, e.g. ["Albacete"], or latitude, longitude and radius_km'
    end

    # --- areas -------------------------------------------------------------

    def resolve_areas
      unknown = []
      areas = @places.filter_map do |name|
        found = @gbif.area(name)
        unknown << name unless found
        found && place_area(found, wider: false)
      end
      areas = areas.uniq { |a| a[:gadm_id] }
      areas << point_area if @point
      raise ArgumentError, "no Spanish province or community found for: #{unknown.join(', ')}" if areas.empty?

      [areas, unknown]
    end

    def place_area(found, wider:)
      gbif_filter = found[:level].zero? ? { country: 'ES' } : { gadmGid: found[:gadm_id] }
      label = found[:parent] ? "#{found[:name]} (#{found[:parent][:name]})" : found[:name]
      { label: label, name: found[:name], gadm_id: found[:gadm_id], level: found[:level], parent: found[:parent],
        wider: wider, gbif_filter: gbif_filter }
    end

    def point_area
      p = @point
      { label: format('Within %<r>g km of %<lat>.4f, %<lng>.4f', r: p[:radius], lat: p[:lat], lng: p[:lng]),
        point: p, wider: false, gbif_filter: { geoDistance: "#{p[:lat]},#{p[:lng]},#{p[:radius]}km" },
        inat_filter: { lat: p[:lat], lng: p[:lng], radius: p[:radius] } }
    end

    # Province -> its community -> Spain, while the area stays thin.
    def wider_areas(requested, gbif_taxon)
      places = requested.select { |a| a[:gadm_id] }
      return [] if places.empty? || !usable?(gbif_taxon)

      seen = places.map { |a| a[:gadm_id] }
      places.each_with_object([]) do |area, extra|
        widen(area, gbif_taxon, seen, extra)
      end
    end

    def widen(area, gbif_taxon, seen, extra)
      current = area
      while current[:level].positive? && thin?(current, gbif_taxon)
        current = wider_of(current)
        return if seen.include?(current[:gadm_id])

        seen << current[:gadm_id]
        extra << current
      end
    end

    def wider_of(area)
      found = area[:level] == 2 && area[:parent] ? @gbif.area(area[:parent][:name]) : nil
      place_area(found || Gbif::Client::SPAIN.dup, wider: true)
    end

    def thin?(area, gbif_taxon)
      @gbif.total(taxon_key: gbif_taxon[:key], filter: area[:gbif_filter]) < THIN
    rescue StandardError
      false
    end

    # --- sources -----------------------------------------------------------

    def gbif_rows(areas, taxon)
      areas.map do |area|
        next source_error(taxon, 'GBIF') unless usable?(taxon)

        gbif_records(area, taxon)
        capture { @gbif.monthly_rows(taxon_key: taxon[:key], filter: area[:gbif_filter]) }
      end
    end

    def gbif_records(area, taxon)
      found = @gbif.occurrences(taxon_key: taxon[:key], filter: area[:gbif_filter], cap: GBIF_RECORD_CAP)
      rows = found[:records].map { |o| Records.from_gbif(o) }
      @records.add('GBIF', area[:label], rows, capped: found[:capped])
    rescue StandardError => e
      @records.error('GBIF', e.message)
    end

    # Histograms for every area, then the current season for requested ones.
    def inaturalist_rows(areas, requested, taxon)
      return [areas.map { source_error(taxon, 'iNaturalist') }, {}] unless usable?(taxon)

      rows = areas.map do |area|
        capture { @inat.monthly_rows(taxon_id: taxon[:id], filter: inat_filter(area)) }
      end
      since = @today - @recent_days
      recent = requested.to_h do |area|
        [area[:label], capture { @inat.recent(taxon_id: taxon[:id], filter: inat_filter(area), since: since) }]
      end
      areas.each { |area| inat_records(area, taxon) }
      [rows, recent]
    end

    def inat_records(area, taxon)
      found = @inat.observations(taxon_id: taxon[:id], filter: inat_filter(area), cap: INAT_RECORD_CAP)
      rows = found[:records].map { |o| Records.from_inat(o) }
      @records.add('iNaturalist', area[:label], rows, capped: found[:capped])
    rescue StandardError => e
      @records.error('iNaturalist', e.message)
    end

    def inat_filter(area)
      return area[:inat_filter] if area[:inat_filter]
      return { place_id: Inaturalist::Client::SPAIN_PLACE_ID } if area[:level].zero?

      place = @inat.place(area[:name])
      raise "no iNaturalist place found for #{area[:name]}" unless place

      { place_id: place[:place_id] }
    end

    def bank_rows(areas)
      fetched = BankCollections.fetch(@species)
      records = fetched[:records]
      gadm = areas.any? { |a| a[:gadm_id] } ? geocode(records) : {}
      rows = areas.map do |area|
        inside = ->(r) { inside?(area, r, gadm) }
        bank_records(area, records, inside)
        BankCollections.row(records, inside: inside)
      end
      { rows: rows, providers: fetched[:providers] }
    rescue StandardError => e
      @records.error('FLAIR-GG bank', e.message)
      { rows: areas.map { { error: "FLAIR-GG banks: #{e.message[0, 200]}" } }, providers: {} }
    end

    # Every bank record placed in the area, dated or not: coverage
    # analysis needs all collecting sites.
    def bank_records(area, records, inside)
      rows = records.select { |r| r[:latitude] && inside.call(r) }.map { |r| Records.from_bank(r) }
      @records.add('FLAIR-GG bank', area[:label], rows)
    end

    def inside?(area, record, gadm)
      if (point = area[:point])
        distance_km(point[:lat], point[:lng], record[:latitude], record[:longitude]) <= point[:radius]
      else
        Array(gadm[cell(record)]).include?(area[:gadm_id])
      end
    end

    # GADM ids for every bank site in Spain, a few lookups at a time.
    def geocode(records)
      cells = records.select { |r| BankCollections.in_spain_box?(r) }.map { |r| cell(r) }.uniq
      cells = cells.first(MAX_GEOCODED_SITES)
      queue = Queue.new
      cells.each { |c| queue << c }
      queue.close # pop then returns nil once the queue is empty
      result = {}
      lock = Mutex.new
      Array.new(GEOCODE_THREADS) do
        Thread.new do
          while (c = queue.pop)
            ids = gadm_ids_at(c)
            lock.synchronize { result[c] = ids }
          end
        end
      end.each(&:join)
      result
    end

    def gadm_ids_at(cell)
      @gbif.gadm_ids_at(*cell)
    rescue StandardError
      []
    end

    def cell(record)
      [record[:latitude].round(2), record[:longitude].round(2)]
    end

    def distance_km(lat1, lng1, lat2, lng2)
      rad = Math::PI / 180
      dlat = (lat2 - lat1) * rad
      dlng = (lng2 - lng1) * rad
      a = (Math.sin(dlat / 2)**2) + (Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * (Math.sin(dlng / 2)**2))
      6371 * 2 * Math.asin(Math.sqrt(a))
    end

    # --- result ------------------------------------------------------------

    def result(taxa, areas, unknown, gbif_rows, inat_rows, recent, banks)
      blocks = areas.each_with_index.map do |area, i|
        rows = { bank_seed_collections: banks[:rows][i] }
               .merge(split(gbif_rows[i], %i[gbif_herbarium gbif_seed_samples gbif_other_observations]))
               .merge(split(inat_rows[i], %i[inat_observations inat_flowering inat_fruiting]))
        { area: area[:label], wider: area[:wider], gadm_id: area[:gadm_id], rows: rows }.compact
      end
      {
        species: @species,
        summary: blocks.map { |b| Summary.sentence(@species, b) },
        taxa: { inaturalist: taxa[:inaturalist], gbif: taxa[:gbif] },
        months: Chart::MONTHS,
        areas: blocks,
        unknown_places: unknown,
        current_season: { days: @recent_days, since: (@today - @recent_days).iso8601, by_area: recent },
        chart_url: chart_url(blocks),
        provenance: provenance(banks[:providers])
      }
    end

    # Saves the records, this answer and a nanopub about both in the LDP.
    # @return [Hash] their URLs and a summary, or {error:} with the summary
    def publish(answer, taxa, areas, providers, started)
      summary = @records.summary
      return summary.merge(error: 'the LDP is not configured on this server') unless LdpStore.configured?

      context = { species: @species, taxa: taxa, providers: providers, started: started, finished: Time.now.utc,
                  areas: areas.map { |a| a[:gadm_id] ? "#{a[:label]} [GADM #{a[:gadm_id]}]" : a[:label] } }
      publication = Publication.new(context)
      inline_chart = answer[:chart_url]
      answer[:chart_url] = Chart.stored_url(publication.key) || inline_chart
      publication.publish(@records.rows, answer).merge(summary)
    rescue StandardError => e
      answer[:chart_url] = inline_chart if inline_chart
      summary.merge(error: "could not save the records to the LDP: #{e.message[0, 200]}")
    end

    def split(rows, keys)
      return keys.to_h { |k| [k, rows] } if rows.is_a?(Hash) && rows[:error]

      rows.slice(*keys)
    end

    def chart_url(blocks)
      areas = blocks.map do |b|
        rows = b[:rows].reject { |_, row| row[:error] }
        { label: b[:area], wider: b[:wider], rows: rows }
      end
      Chart.url(species: @species, areas: areas, generated: @today.iso8601)
    end

    def provenance(providers)
      {
        queried: @today.iso8601,
        sources: ['iNaturalist API v1 (verifiable observations; phenology = "Flowers and Fruits" annotations)',
                  'GBIF occurrence API (GADM areas)',
                  'FLAIR-GG bank SPARQL data services found through the FLAIR-GG VP (MCPD collecting date)'],
        bank_providers: providers,
        notes: ['iNaturalist hides the exact location of sensitive records (up to ~31 km off), ' \
                'so point-and-radius counts near the edge are approximate.',
                'Counts pool all years; a single year can be early or late.']
      }
    end

    def capture
      yield || { error: 'not found' }
    rescue StandardError => e
      { error: e.message[0, 200] }
    end

    def usable?(taxon)
      taxon.is_a?(Hash) && !taxon[:error]
    end

    def source_error(taxon, source)
      reason = taxon.is_a?(Hash) && taxon[:error] ? taxon[:error] : 'species not found'
      { error: "#{source}: #{reason}" }
    end
  end
end
