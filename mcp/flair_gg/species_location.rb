require 'csv'
require_relative '../core/tool'
require_relative 'bank_answer'
require_relative 'client'
require_relative 'coordinate_parser'
require_relative 'reference_notebooks'

module FlairGg
  module Tools
    # Collecting-site coordinates for a species, from every bank offering
    # Coordinates_by_species, with decimal degrees added by
    # {CoordinateParser}. Same name and wording as the VP's tool (0.4.9); since
    # 0.2.6 the answer is bounded (Mcp::AnswerBudget) and saved (BankAnswer).
    class SpeciesLocation < Mcp::Tool
      # Query parameter every Coordinates_by_species bank expects.
      PROVIDER_PARAMETER = 'speciesname'.freeze

      tool_name 'species_location'
      title 'Where FLAIR-GG bank samples were collected'
      summary 'Finds where a plant species was collected: the collecting-site coordinates of every sample of it ' \
              'held by FLAIR-GG banks.'

      description <<~TEXT
        Every germplasm bank in the FLAIR-GG network offering this lookup is queried; banks are found automatically through the VP's service discovery.

        species_name is matched as a case-insensitive substring of each bank's scientific names, so a genus ("Narcissus") returns all of its species and a full name ("Narcissus bujei") narrows it down. Prefer the full name: a short fragment can return thousands of rows.

        If no bank returns any rows and the name may be a synonym, a misspelling or from another taxonomy, tell the user and offer to look up its World Flora Online accepted name with wfo_name_match, then search again with that name. Ask first: do not call wfo_name_match on your own.

        Returns {"species_name", "summary", "banks", "notes", "files"}:
        - summary: banks_asked, banks_answered, banks_failed, records, without_coordinates (over all banks).
        - banks: keyed by bank endpoint URL. Each value is either {"error": "..."} (that bank failed; the others still return normally) or {"records": N, "without_coordinates": M, "rows": [...]}, plus "rows_not_shown" when the answer was shortened.
        - notes: when the answer was too long (over about #{Mcp::AnswerBudget::MAX_TOKENS} tokens), each bank shows only its first rows; the note says how many were left out. Tell the user, and work from the saved CSV, or ask about a narrower name, rather than treating the rows shown as all there are.
        - files: key, records_csv (every row from every bank, with a bank column), answer_json (the complete answer) and nanopub (which banks answered, and when). Write the key out in full as "Notebook key". null when this server keeps no files.
        Each row keeps the bank's own fields (scientific_name, accession_number, latitude, longitude) and adds:
        - decimal_latitude, decimal_longitude: WGS84 decimal degrees, already converted from whatever encoding the bank used. Always map, plot or compute with these, never with the raw latitude/longitude strings, and do not re-parse the raw strings yourself. null means the raw value could not be converted safely: leave that row off a map and say how many rows were left off.
        - coordinate_format: how the raw value was read. decimal; mcpd_dm (degrees and minutes, e.g. 2822--N); mcpd_dms (degrees, minutes, seconds, e.g. 0013042W); dms (e.g. 42 52 47.26N); stripped_decimal_inferred (a decimal that lost its point, e.g. 36252800, with the point placed so the site falls in Spain or the Canary Islands - less certain, so say so if it matters). When the decimals are null: utm_unknown_zone, stripped_decimal_unresolved, missing or unparseable. Two different formats in one row show as "latitude-format / longitude-format".
        - multi_site: only present when the bank listed several sites in one cell ("2 of 3"); each site is its own row.

        Samples from outside Spain are real (several banks hold material collected abroad), not errors.

        The reference notebook below shows how this data is usually presented and mapped. Its own coordinate-parsing function is superseded by decimal_latitude/decimal_longitude here: use these fields instead of reproducing it.

        #{ReferenceNotebooks.hint('coordinates_by_species.ipynb')}
      TEXT

      param :species_name, required: true, type: 'string',
                           description: 'Scientific name, or part of one, e.g. "Narcissus bujei" or "Narcissus"'

      # Saves three public files per call (CSV, answer, nanopub).
      annotations readOnlyHint: false, idempotentHint: false

      example 'A species several banks hold', species_name: 'Papaver rhoeas'

      def self.run(args)
        species_name = args['species_name'].to_s.strip
        raise Mcp::ToolError, 'species_name is required' if species_name.empty?

        started = Time.now
        banks = Client.each_bank(Client::COORDINATES_BY_SPECIES) do |endpoint|
          rows_from_csv(Client.fetch(endpoint, { PROVIDER_PARAMETER => species_name }, accept: 'text/csv'))
        end
        full = { 'species_name' => species_name, 'summary' => totals(banks), 'banks' => banks }
        BankAnswer.finish(full, tool: tool_name, title: "Collecting sites of #{species_name}",
                                columns: BankAnswer.columns(banks), started: started, finished: Time.now)
      rescue Http::Error => e
        raise Mcp::SourceError, "The FLAIR-GG Virtual Platform could not list the banks (#{e.message}). " \
                                'Try again later.'
      end

      def self.totals(banks)
        answered = banks.values.reject { |result| result.key?(:error) }
        { 'banks_asked' => banks.size, 'banks_answered' => answered.size,
          'banks_failed' => banks.size - answered.size, 'records' => answered.sum { |r| r[:records] },
          'without_coordinates' => answered.sum { |r| r[:without_coordinates] } }
      end

      # One bank's CSV as rows with decimal coordinates added, or {error:}.
      def self.rows_from_csv(body)
        table = CSV.parse(body, headers: true)
        missing = %w[latitude longitude] - table.headers.compact
        return { error: "Unexpected response, no #{missing.join('/')} column: #{body[0, 200]}" } unless missing.empty?

        rows = table.flat_map do |row|
          raw = row.to_h
          CoordinateParser.parse_pair(raw['latitude'], raw['longitude']).map do |site|
            raw.merge(site.transform_keys(&:to_s))
          end
        end
        { records: rows.size, without_coordinates: rows.count { |r| r['decimal_latitude'].nil? }, rows: rows }
      end
      private_class_method :rows_from_csv
    end
  end
end
