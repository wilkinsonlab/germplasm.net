require_relative '../core/http'

module Gbif
  # GBIF API: taxon match, GADM area lookup and reverse geocoding, and
  # month facets of occurrence records split by kind of record. Moved from
  # the FLAIR-GG VP (lib/mcp_tools/timing/gbif.rb, 0.4.9); only the module
  # name and the HTTP helper changed.
  class Client
    API = 'https://api.gbif.org/v1'.freeze

    # iNaturalist's research-grade dataset in GBIF. Its records are
    # already counted from iNaturalist directly, so they are subtracted
    # from GBIF's human observations rather than counted twice.
    INATURALIST_DATASET = '50c9509d-22c7-4a22-a47d-8c48425ef4a7'.freeze

    SPAIN = { gadm_id: 'ESP', name: 'Spain', level: 0, parent: nil }.freeze

    def initialize
      @reverse_cache = {}
      @mutex = Mutex.new
    end

    # @return [Hash, nil] {key:, name:} of the accepted GBIF taxon
    def taxon(name)
      body = Http.get_json("#{API}/species/match", { name: name, kingdom: 'Plantae' })
      return nil if body['matchType'] == 'NONE' || !body['usageKey']

      { key: body['acceptedUsageKey'] || body['usageKey'], name: body['scientificName'],
        match_type: body['matchType'] }
    end

    # A Spanish province (GADM level 2) or autonomous community (level 1)
    # by name; "Spain"/"España" gives the whole country.
    # @return [Hash, nil] {gadm_id:, name:, level:, parent: {gadm_id:, name:}}
    def area(name)
      return SPAIN.dup if name.strip.match?(/\A(spain|españa|espana)\z/i)

      [2, 1].each do |level|
        hit = gadm_search(name, level)
        return gadm_area(hit, level) if hit
      end
      nil
    end

    # GADM ids (all levels) of the point, cached per ~1 km cell.
    # Thread-safe: bank sites are geocoded from several threads.
    # @return [Array<String>]
    def gadm_ids_at(lat, lng)
      key = [lat.round(2), lng.round(2)]
      cached = @mutex.synchronize { @reverse_cache[key] }
      return cached if cached

      ids = Http.get_json("#{API}/geocode/reverse", { lat: lat, lng: lng })
                .select { |r| r['type'].to_s.start_with?('GADM') }.map { |r| r['id'] }
      @mutex.synchronize { @reverse_cache[key] = ids }
    end

    # Monthly counts by kind of record.
    # @param filter [Hash] {gadmGid:}, {country:} or {geoDistance:}
    # @return [Hash] row name => {n:, no_month:, months: [12]}
    def monthly_rows(taxon_key:, filter:)
      base = { taxonKey: taxon_key }.merge(filter)
      observations = month_facets(base.merge(basisOfRecord: 'HUMAN_OBSERVATION'))
      inat_share = month_facets(base.merge(basisOfRecord: 'HUMAN_OBSERVATION', datasetKey: INATURALIST_DATASET))
      {
        gbif_herbarium: month_facets(base.merge(basisOfRecord: 'PRESERVED_SPECIMEN')),
        gbif_seed_samples: month_facets(base.merge(basisOfRecord: %w[LIVING_SPECIMEN MATERIAL_SAMPLE]), years: true),
        gbif_other_observations: subtract(observations, inat_share)
      }
    end

    # Total GBIF records for the taxon in the area, all kinds.
    def total(taxon_key:, filter:)
      Http.get_json("#{API}/occurrence/search", { taxonKey: taxon_key, limit: 0 }.merge(filter))['count'].to_i
    end

    PAGE = 300 # GBIF's maximum
    MAX_PAGES = 10

    # Occurrences with usable coordinates, iNaturalist's copies left out
    # (they are fetched from iNaturalist itself).
    # @return [Hash] {records: [GBIF occurrence hashes], capped: bool}
    def occurrences(taxon_key:, filter:, cap:)
      kept = []
      MAX_PAGES.times do |page|
        body = Http.get_json("#{API}/occurrence/search", { taxonKey: taxon_key, hasCoordinate: true,
                                                           hasGeospatialIssue: false, limit: PAGE,
                                                           offset: page * PAGE }.merge(filter))
        kept.concat(Array(body['results']).reject { |r| r['datasetKey'] == INATURALIST_DATASET })
        return { records: kept.first(cap), capped: kept.size > cap } if kept.size >= cap
        return { records: kept, capped: false } if body['endOfRecords']
      end
      { records: kept, capped: true }
    end

    private

    def gadm_search(name, level)
      results = Http.get_json("#{API}/geocode/gadm/search", { q: name, gadmLevel: level })['results'] || []
      results.find { |r| r['id'].to_s.start_with?('ESP.') }
    end

    def gadm_area(hit, level)
      parent = Array(hit['higherRegions']).reject { |r| r['id'] == 'ESP' }.last
      { gadm_id: hit['id'], name: hit['name'], level: level,
        parent: parent && { gadm_id: parent['id'], name: parent['name'] } }
    end

    # @param years [Boolean] also list the distinct years with records
    #   (a single year usually means a single collecting trip)
    def month_facets(params, years: false)
      facets = { facet: years ? %w[month year] : 'month', 'month.facetLimit': 12 }
      facets[:'year.facetLimit'] = 300 if years
      body = Http.get_json("#{API}/occurrence/search", params.merge(limit: 0).merge(facets))
      by_month = facet_counts(body, 'MONTH')
      months = (1..12).map { |m| by_month[m].to_i }
      row = { n: body['count'].to_i, no_month: body['count'].to_i - months.sum, months: months }
      years ? row.merge(years: facet_counts(body, 'YEAR').keys.sort) : row
    end

    def facet_counts(body, field)
      counts = Array(body['facets']).find { |f| f['field'] == field }&.fetch('counts', []) || []
      counts.to_h { |c| [c['name'].to_i, c['count'].to_i] }
    end

    def subtract(all, part)
      months = all[:months].zip(part[:months]).map { |a, b| [a - b, 0].max }
      n = [all[:n] - part[:n], 0].max
      { n: n, no_month: [n - months.sum, 0].max, months: months }
    end
  end
end
