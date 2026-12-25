require 'uri'
require_relative '../core/tool'
require_relative '../core/saved_result'
require_relative 'client'

module Gbif
  module Tools
    # Where a species has been recorded, from GBIF: the points with their
    # coordinates, saved on the server and returned as a key, never as a
    # list (a common species has tens of thousands). The first step of a
    # gap analysis: the "wild" side, compared with the banks' accessions
    # (species_location) unit by unit (assign_units, unit_coverage).
    class OccurrencePoints < Mcp::Tool
      MAX_POINTS = 20_000
      PAGE = Client::PAGE
      THREADS = 4
      GADM_ID = /\A[A-Z]{3}(\.\d+)*(_\d+)?\z/
      COLUMNS = %w[id latitude longitude scientific_name basis_of_record year coordinate_uncertainty_m
                   country_code gadm_level1 gadm_level2 dataset_key].freeze

      tool_name 'occurrence_points'
      title 'Where a species has been recorded (GBIF)'
      summary 'Saves every GBIF occurrence point of a species in one or more areas and returns its key, for ' \
              'assign_units and gap analysis.'

      description <<~TEXT
        The points are saved on the server, not returned: pass the key in files.key to assign_units as points_key. Records without coordinates, with geospatial issues flagged by GBIF, or marked absent are left out; all kinds of record are kept (observations, herbarium specimens, living collections...), and summary.by_basis_of_record counts them.

        areas: one or more areas, each a country code ("ES"), a GADM identifier ("ESP.4_1"), or a place name that GADM knows ("Castilla-La Mancha", "Spain"). Several areas are joined. Check summary.areas: it says which area each name was taken to be.

        Returns {"species", "summary", "notes", "files"}:
        - species: the name asked, and GBIF's matching taxon (its key and name; synonyms are included).
        - summary: areas, gbif_records (how many GBIF holds), points (how many were saved: at most #{MAX_POINTS}), capped (true when GBIF holds more than were saved: then results cover only part of the records, so say so), by_basis_of_record, datasets (how many GBIF datasets the points come from), gbif_portal (the same search on gbif.org, for the user).
        - notes: things to tell the user.
        - files: key (give it to assign_units as points_key, and write it out in full as "Notebook key"), points_csv (one row per occurrence), answer_json, nanopub (the query, and the datasets that contributed). null when this server keeps no files: then this tool cannot help.
        GBIF asks users to cite it: "GBIF.org (date) GBIF Occurrence Search" and, for a publication, a GBIF download with its DOI (made at gbif.org with a free account).
      TEXT

      param :species_name, required: true, type: 'string',
                           description: 'Scientific name, e.g. "Papaver rhoeas".'
      param :areas, required: true, type: 'array', minItems: 1, maxItems: 20, items: { type: 'string' },
                    description: 'Areas to search: country codes ("ES"), GADM identifiers ("ESP.4_1") or ' \
                                 'place names ("Castilla-La Mancha"), e.g. ["Comunidad de Madrid", "Castilla y León"].'

      # Saves three public files per call.
      annotations readOnlyHint: false, idempotentHint: false

      example 'Papaver rhoeas in two autonomous communities', species_name: 'Papaver rhoeas',
                                                              areas: ['Comunidad de Madrid', 'Castilla-La Mancha']

      def self.run(args)
        name = args['species_name'].to_s.strip
        raise Mcp::ToolError, 'species_name is required' if name.empty?

        started = Time.now
        client = Client.new
        taxon = client.taxon(name) or
          raise Mcp::ToolError, "GBIF does not know the name \"#{name}\". Check the spelling, or try the " \
                                'accepted name.'
        areas = Array(args['areas']).map { |area| resolve(area.to_s.strip) }
        filter = filter(areas)
        found = fetch(taxon[:key], filter)
        answer(name, taxon, areas, filter, found, started)
      rescue Http::Error => e
        raise Mcp::SourceError, "GBIF (api.gbif.org) failed (#{e.message}). This is a problem at GBIF, not in " \
                                'Germplasm.NET; try again later.'
      end

      # An area as GBIF filters by it: {'asked', 'filter' => [param, value], 'name', 'level'}.
      # @raise [Mcp::ToolError] for a name GADM does not know
      def self.resolve(text)
        raise Mcp::ToolError, 'An area is empty.' if text.empty?

        code(text) || place(text)
      end

      # A country code or GADM id, taken as it is; nil for anything else.
      def self.code(text)
        return { 'asked' => text, 'filter' => ['country', text.upcase], 'name' => text.upcase } \
          if text.match?(/\A[A-Za-z]{2}\z/)

        { 'asked' => text, 'filter' => ['gadmGid', text], 'name' => text } if text.match?(GADM_ID)
      end

      # A place name, looked up in GADM (through GBIF): an exact name (or
      # variant) at the highest level wins; the other exact ones are noted.
      def self.place(text)
        hits = Http.get_json("#{Client::API}/geocode/gadm/search", { q: text, limit: 20 })['results'] || []
        exact = hits.select { |h| [h['name'], *h['variantName']].compact.any? { |n| n.casecmp?(text) } }
        pick = (exact.empty? ? hits : exact).min_by { |h| h['gadmLevel'].to_i }
        raise Mcp::ToolError, "GADM knows no area called \"#{text}\". Try its official name or a GADM id." unless pick

        { 'asked' => text, 'filter' => ['gadmGid', pick['id']], 'name' => area_name(pick),
          'level' => pick['gadmLevel'], 'other_matches' => others(exact, pick) }.compact
      end

      def self.area_name(hit)
        higher = Array(hit['higherRegions']).map { |r| r['name'] }
        ([hit['name']] + higher.reverse).uniq.join(', ')
      end

      def self.others(exact, pick)
        rest = (exact - [pick]).map { |h| "#{area_name(h)} (#{h['id']})" }
        rest.empty? ? nil : rest
      end

      # {'country' => [...], 'gadmGid' => [...]}: GBIF ORs repeated values.
      def self.filter(areas)
        areas.group_by { |a| a['filter'][0] }.transform_values { |list| list.map { |a| a['filter'][1] }.uniq }
      end

      def self.base_params(taxon_key, filter)
        { taxonKey: taxon_key, hasCoordinate: true, hasGeospatialIssue: false, occurrenceStatus: 'PRESENT' }
          .merge(filter.transform_keys(&:to_sym))
      end

      # The first page tells how many there are; the rest are fetched a few
      # at a time (GBIF pages hold at most 300 records).
      # @return [Hash] {count:, records: [row hashes]}
      def self.fetch(taxon_key, filter)
        params = base_params(taxon_key, filter)
        first = page(params, 0)
        count = first['count'].to_i
        offsets = (PAGE...[count, MAX_POINTS].min).step(PAGE).to_a
        pages = offsets.each_slice(THREADS).flat_map do |group|
          group.map { |offset| Thread.new { page(params, offset) } }.map(&:value)
        end
        records = ([first] + pages).flat_map { |body| Array(body['results']) }.first(MAX_POINTS)
        { count: count, records: records.filter_map { |r| row(r) }.uniq { |r| r['id'] } }
      end

      def self.page(params, offset)
        Http.get_json("#{Client::API}/occurrence/search", params.merge(limit: PAGE, offset: offset))
      end

      # One saved row, or nil without usable coordinates.
      def self.row(record)
        lat = record['decimalLatitude']
        lon = record['decimalLongitude']
        return unless lat.is_a?(Numeric) && lon.is_a?(Numeric)

        gadm = record['gadm'] || {}
        { 'id' => record['key'].to_s, 'latitude' => lat, 'longitude' => lon,
          'scientific_name' => record['scientificName'], 'basis_of_record' => record['basisOfRecord'],
          'year' => record['year'], 'coordinate_uncertainty_m' => record['coordinateUncertaintyInMeters'],
          'country_code' => record['countryCode'], 'gadm_level1' => gadm.dig('level1', 'name'),
          'gadm_level2' => gadm.dig('level2', 'name'), 'dataset_key' => record['datasetKey'] }
      end

      def self.answer(name, taxon, areas, filter, found, started)
        records = found[:records]
        datasets = records.map { |r| r['dataset_key'] }.compact.tally.sort_by { |_, n| -n }.to_h
        summary = { 'areas' => areas, 'gbif_records' => found[:count], 'points' => records.size,
                    'capped' => found[:count] > MAX_POINTS,
                    'by_basis_of_record' => records.map { |r| r['basis_of_record'] }.tally,
                    'datasets' => datasets.size, 'gbif_portal' => portal(taxon[:key], filter) }
        notes = notes(summary, areas)
        full = { 'species' => { 'asked' => name, 'gbif_taxon_key' => taxon[:key], 'gbif_name' => taxon[:name] },
                 'summary' => summary, 'notes' => notes }
        files = save(full.merge('datasets' => datasets), records, taxon, filter, datasets, started)
        full.merge('files' => files)
      end

      def self.notes(summary, areas)
        notes = []
        if summary['capped']
          notes << "GBIF holds #{summary['gbif_records']} records here; only the first #{MAX_POINTS} were saved, " \
                   'so results built on them cover part of the records. Ask for smaller areas to cover them all.'
        end
        areas.select { |a| a['other_matches'] }.each do |a|
          notes << "\"#{a['asked']}\" was taken to be #{a['name']} (#{a['filter'][1]}); it could also be " \
                   "#{a['other_matches'].join('; ')}. Give a GADM id to choose another."
        end
        notes << 'GBIF found no records with usable coordinates here.' if summary['points'].zero?
        notes
      end

      # The same search in GBIF's portal, for people.
      def self.portal(taxon_key, filter)
        query = [['taxon_key', taxon_key], %w[has_coordinate true], %w[has_geospatial_issue false],
                 %w[occurrence_status present]]
        filter.each do |param, values|
          values.each { |v| query << [param == 'gadmGid' ? 'gadm_gid' : 'country', v] }
        end
        "https://www.gbif.org/occurrence/search?#{URI.encode_www_form(query)}"
      end

      def self.api_query(taxon_key, filter)
        params = base_params(taxon_key, filter).flat_map { |k, v| Array(v).map { |one| [k, one] } }
        "#{Client::API}/occurrence/search?#{URI.encode_www_form(params)}"
      end

      def self.save(full, records, taxon, filter, datasets, started)
        query = api_query(taxon[:key], filter)
        Mcp::SavedResult.save(
          title: "GBIF occurrences of #{taxon[:name]}", started: started, finished: Time.now,
          method: "GBIF's occurrence search was asked for every record of the taxon with coordinates, no " \
                  'geospatial issue and status present, in the areas named, by the Germplasm.NET MCP ' \
                  "server's occurrence_points tool (at most #{MAX_POINTS} records).",
          derived_from: [query], used: [query] + datasets.keys.map { |k| "https://www.gbif.org/dataset/#{k}" },
          rights: "Occurrence data from GBIF.org (#{Time.now.utc.strftime('%Y-%m-%d')}), from #{datasets.size} " \
                  'datasets, each under its own licence (CC0, CC BY or CC BY-NC). Cite GBIF.org with the date ' \
                  'and, for a publication, a GBIF download DOI.',
          csv_name: 'points_csv', header: COLUMNS, rows: records.map { |r| r.values_at(*COLUMNS) }, answer: full
        )
      end
    end
  end
end
