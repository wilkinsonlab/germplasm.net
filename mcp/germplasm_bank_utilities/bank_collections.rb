require 'csv'
require_relative '../flair_gg/client'
require_relative '../flair_gg/coordinate_parser'

module GermplasmBankUtilities
  # The FLAIR-GG banks' own collecting dates for a species: the days
  # each bank actually collected germplasm (usually seed) at each site.
  #
  # Every bank publishes a SPARQL DataService in its FAIR Data Point
  # (dcterms:type edam:format_3790), found through the FLAIR-GG VP's
  # public service discovery ({FlairGg::Client.service_endpoints}). The query sent is the fixed template
  # below; the only thing substituted is the species name, which must
  # pass {SAFE_NAME} and is inserted as a SPARQL string literal. Nothing
  # an agent writes is ever sent as SPARQL. A SPARQL service that is not
  # a germplasm store simply returns no rows.
  class BankCollections
    SPARQL_SERVICE_TYPE = 'http://edamontology.org/format_3790'.freeze

    SAFE_NAME = /\A[\p{L} .×-]{3,100}\z/

    # Same graph pattern as the banks' shared species_location query
    # (Data Service Configs/Shallot/shared-queries/species_location.rq),
    # plus the MCPD collecting date (fao:0000132). Not fao:0000131: that
    # is the date the bank acquired the material.
    QUERY = <<~SPARQL.freeze
      PREFIX sio: <http://semanticscience.org/resource/SIO_>
      PREFIX fao: <https://w3id.org/fao-ipgr/multi-passport-descriptor.owl#CO_020:>
      PREFIX dwc: <http://rs.tdwg.org/dwc/terms/>
      PREFIX bco: <http://purl.obolibrary.org/obo/BCO_>
      SELECT DISTINCT ?scientific_name ?accession_number ?collecting_date ?latitude ?longitude
      WHERE {
        ?accession sio:000300 ?accession_number .
        ?accession a fao:0000089 .
        ?germplasm sio:000671 ?accession .
        ?germplasm bco:0000087 ?taxon .
        ?taxon dwc:scientificName ?scientific_name .
        FILTER(CONTAINS(LCASE(STR(?scientific_name)), LCASE("|||NAME|||")))
        ?accessionl sio:000300 ?accession_number .
        ?germplasml sio:000671 ?accessionl .
        ?collection_process sio:000229 ?germplasml .
        OPTIONAL { ?collection_process fao:0000132 ?collecting_date }
        OPTIONAL {
          ?geolocation sio:000145 ?collection_process .
          ?geolocation dwc:decimalLatitude ?latitude .
          ?geolocation dwc:decimalLongitude ?longitude .
        }
      }
    SPARQL

    # A date counts only if it has a real month. A full date on 1 January
    # is set aside too: banks use it as a placeholder for "year only".
    MONTH_PRECISE = /\A(\d{4})-(\d{2})(?:-(\d{2}))?/

    # Rough box around Spain incl. the Canaries and Balearics: sites
    # outside it are never reverse-geocoded for a Spanish place.
    SPAIN_BOX = { lat: 27.0..44.5, lng: -18.5..4.6 }.freeze

    def self.query_for(species_name)
      unless species_name.match?(SAFE_NAME)
        raise ArgumentError, "species_name has characters that can't be used: #{species_name}"
      end

      QUERY.sub('|||NAME|||', species_name)
    end

    # Collection events from every bank, one per accession and date.
    # @return [Hash] {records: [...], providers: {endpoint => count | {error:}}}
    def self.fetch(species_name)
      query = query_for(species_name)
      providers = {}
      records = FlairGg::Client.service_endpoints(SPARQL_SERVICE_TYPE).flat_map do |endpoint|
        rows = fetch_provider(endpoint, query)
        providers[endpoint] = rows.is_a?(Hash) ? rows : rows.size
        rows.is_a?(Hash) ? [] : rows
      end
      { records: records, providers: providers }
    end

    # The banks' servers refuse a query whose line breaks arrive encoded
    # (HTTP 400), so it goes on one line, as the VP sends it. Safe for this
    # query: its only "#" are inside <IRIs>, so no line is a comment.
    def self.fetch_provider(endpoint, query)
      one_line = query.gsub(/\s*\r?\n\s*/, ' ').strip
      parse(endpoint, FlairGg::Client.fetch(endpoint, { 'query' => one_line }, accept: 'text/csv'))
    rescue StandardError => e
      { error: e.message[0, 200] }
    end

    def self.parse(endpoint, body)
      # Some endpoints (e.g. UniProt) write "a, b" headers; a header-only
      # answer is a valid empty result.
      table = CSV.parse(body, headers: true, header_converters: ->(h) { h.to_s.strip })
      return { error: "unexpected response: #{body[0, 120]}" } unless table.headers.include?('accession_number')

      seen = {}
      table.filter_map do |row|
        key = [row['accession_number'], row['collecting_date']]
        next if seen[key]

        seen[key] = true
        record(endpoint, row.to_h)
      end
    end

    # Keeps the bank's own coordinate strings next to the converted ones
    # (the coordinate policy), and how they were read. A cell listing
    # several sites is placed at the first; +sites+ says how many.
    def self.record(endpoint, row)
      sites = FlairGg::CoordinateParser.parse_pair(row['latitude'], row['longitude'])
      site = sites.first || {}
      {
        bank: endpoint, accession: row['accession_number'], scientific_name: row['scientific_name'],
        date: row['collecting_date'].to_s.strip, month: month_of(row['collecting_date']),
        latitude: site[:decimal_latitude], longitude: site[:decimal_longitude],
        verbatim_latitude: row['latitude'].to_s, verbatim_longitude: row['longitude'].to_s,
        coordinate_format: site[:coordinate_format], sites: sites.size
      }
    end

    # @return [Integer, Symbol] 1..12, or :year_only, :first_of_january, :no_date
    def self.month_of(date)
      text = date.to_s.strip
      return :no_date if text.empty?

      m = text.match(MONTH_PRECISE)
      return :year_only unless m
      return :first_of_january if m[3] == '01' && m[2] == '01'

      m[2].to_i.between?(1, 12) ? m[2].to_i : :year_only
    end

    def self.in_spain_box?(record)
      record[:latitude] && SPAIN_BOX[:lat].cover?(record[:latitude]) && SPAIN_BOX[:lng].cover?(record[:longitude])
    end

    # Monthly row for the records inside an area.
    # @param inside [Proc] record => true/false
    # @return [Hash] {n:, months:, set_aside: {...}, collections: [...]}
    # @param inside [Proc] record -> true if it lies in the area
    # @return [Hash] {n:, months:, set_aside:, collections:}; set_aside.no_coordinates
    #   counts the species' records that cannot be placed in any area
    def self.row(records, inside:, limit: 40)
      placed = records.select { |r| r[:latitude] }
      local = placed.select { |r| inside.call(r) }
      tally = local.map { |r| r[:month] }.tally
      dated = local.select { |r| r[:month].is_a?(Integer) }
      {
        n: dated.size, months: (1..12).map { |m| tally[m].to_i },
        years: dated.map { |r| r[:date][0, 4].to_i }.uniq.sort,
        set_aside: { year_only: tally[:year_only].to_i, first_of_january: tally[:first_of_january].to_i,
                     no_date: tally[:no_date].to_i, no_coordinates: records.size - placed.size },
        collections: listing(dated, limit)
      }
    end

    def self.listing(records, limit)
      records.sort_by { |r| r[:date] }.first(limit).map do |r|
        r.slice(:bank, :accession, :scientific_name, :date, :latitude, :longitude)
      end
    end

    private_class_method :fetch_provider, :parse, :record, :listing
  end
end
