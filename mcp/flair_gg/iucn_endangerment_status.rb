require 'csv'
require_relative '../core/tool'
require_relative 'bank_answer'
require_relative 'client'
require_relative 'reference_notebooks'

module FlairGg
  module Tools
    # The IUCN category lookup, from every bank offering it. Same name and
    # wording as the VP's tool (0.4.9). Until 0.2.5 it passed on each bank's
    # raw CSV, the largest answer of all (about 12,000 tokens); since 0.2.6
    # the rows are parsed, counted per category, saved, and bounded
    # (BankAnswer).
    class IucnEndangermentStatus < Mcp::Tool
      tool_name 'iucn_endangerment_status'
      title 'IUCN categories held by FLAIR-GG banks'
      summary 'Gets the IUCN Red List categories that every FLAIR-GG germplasm bank currently lists for its ' \
              'species. No parameters.'

      description <<~TEXT
        Executes the IUCN Red List endangerment-category lookup against every live IUCN_categorization data service currently discoverable in the FLAIR-GG network. Providers are found via the VP's own service discovery (not a hand-written SPARQL query), so newly added or relocated providers are picked up automatically.

        This is a fixed lookup - takes no parameters - each matching provider returns whatever IUCN-categorized records it currently has.

        Returns {"summary", "banks", "notes", "files"}:
        - summary: banks_asked, banks_answered, banks_failed, species (rows over all banks) and by_category (how many species in each category, e.g. "VU": 120; the code is the end of the bank's category URI).
        - banks: keyed by provider endpoint URL. Each value is either {"error": "..."} (that provider failed; the others still return normally) or {"species": N, "by_category": {...}, "rows": [...]}, each row with the bank's own fields (e.g. plant_scientificName, IUCN_endangerment_category), plus "rows_not_shown" when the answer was shortened.
        - notes: when the answer was too long (over about #{Mcp::AnswerBudget::MAX_TOKENS} tokens), each bank shows only its first rows; the note says how many were left out. The counts are always complete: answer "how many" questions from them, and use the saved CSV for full lists.
        - files: key, records_csv (every row from every bank, with a bank column), answer_json (the complete answer) and nanopub (which banks answered, and when). Write the key out in full as "Notebook key". null when this server keeps no files.

        #{ReferenceNotebooks.hint('iucn_categorization.ipynb')}
      TEXT

      # Saves three public files per call (CSV, answer, nanopub).
      annotations readOnlyHint: false, idempotentHint: false

      def self.run(_args)
        started = Time.now
        banks = Client.each_bank(Client::IUCN_CATEGORIZATION) { |endpoint| rows_from_csv(Client.fetch(endpoint)) }
        full = { 'summary' => totals(banks), 'banks' => banks }
        BankAnswer.finish(full, tool: tool_name, title: 'IUCN categories listed by the FLAIR-GG banks',
                                columns: BankAnswer.columns(banks), started: started, finished: Time.now)
      rescue Http::Error => e
        raise Mcp::SourceError, "The FLAIR-GG Virtual Platform could not list the banks (#{e.message}). " \
                                'Try again later.'
      end

      def self.totals(banks)
        answered = banks.values.reject { |result| result.key?(:error) }
        by_category = Hash.new(0)
        answered.each { |result| result[:by_category].each { |code, n| by_category[code] += n } }
        { 'banks_asked' => banks.size, 'banks_answered' => answered.size,
          'banks_failed' => banks.size - answered.size, 'species' => answered.sum { |r| r[:species] },
          'by_category' => by_category.sort.to_h }
      end

      # One bank's CSV as rows with counts per category, or {error:}.
      def self.rows_from_csv(body)
        table = CSV.parse(body.to_s, headers: true)
        column = table.headers.compact.find { |h| h.match?(/category/i) }
        return { error: "Unexpected response, no category column: #{body.to_s[0, 200]}" } unless column

        rows = table.map(&:to_h)
        by_category = rows.map { |row| category_code(row[column]) }.tally.sort.to_h
        { species: rows.size, by_category: by_category, rows: rows }
      rescue CSV::MalformedCSVError => e
        { error: "Unexpected response, not CSV (#{e.message}): #{body.to_s[0, 200]}" }
      end

      # "http://rs.gbif.org/vocabulary/iucn/threat_status/VU" => "VU"
      def self.category_code(value)
        value.to_s.strip.split('/').last || ''
      end
      private_class_method :rows_from_csv, :category_code
    end
  end
end
