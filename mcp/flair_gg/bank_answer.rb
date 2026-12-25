require_relative '../core/answer_budget'
require_relative '../core/ldp_store'
require_relative 'publication'

module FlairGg
  # The answer of a tool that gathers rows from every FLAIR-GG bank
  # (species_location, iucn_endangerment_status): the complete answer is
  # saved in the LDP (Publication), and the one returned keeps only as many
  # of each bank's first rows as fit within Mcp::AnswerBudget, saying how
  # many were left out and where they are. REST callers get the same answer
  # (Mark, 2026-12-25).
  module BankAnswer
    module_function

    # @param full [Hash] the complete answer; its 'banks' value maps each
    #   endpoint to {rows: [...], ...} or {error: "..."}
    # @param publication [Hash] Publication's keywords except banks: and key:
    # @return [Hash] the answer to return, with 'notes' and 'files'
    def finish(full, publication)
      files = save(full, publication)
      answer = full.merge('notes' => [], 'files' => files)
      return answer if Mcp::AnswerBudget.fits?(answer)

      banks = full['banks']
      most = banks.values.map { |result| rows(result).size }.max.to_i
      shortened = ->(n) { shortened(answer, banks, n, where(files)) }
      shortened.call(Mcp::AnswerBudget.largest_fitting(most) { |n| shortened.call(n) })
    end

    # The answer with each bank's first +n+ rows, and the note saying so.
    def shortened(answer, banks, shown, where)
      left = banks.values.sum { |result| [rows(result).size - shown, 0].max }
      answer.merge('banks' => first_rows(banks, shown),
                   'notes' => [Mcp::AnswerBudget.note("#{left} rows (at most #{shown} rows a bank are shown)",
                                                      where)])
    end

    def where(files)
      return 'every row is in the saved files (files.records_csv)' if files.is_a?(Hash) && files['records_csv']

      'ask a narrower question to see them all'
    end

    # Each bank with at most +shown+ rows, and how many it has beyond them.
    def first_rows(banks, shown)
      banks.transform_values do |result|
        all = rows(result)
        next result if all.size <= shown

        result.merge(rows: all.first(shown), rows_not_shown: all.size - shown)
      end
    end

    def rows(result)
      return [] unless result.is_a?(Hash)

      result[:rows] || result['rows'] || []
    end

    # Every field the rows have, in the order first seen (banks may differ).
    def columns(banks)
      banks.values.flat_map { |result| rows(result).flat_map(&:keys) }.map(&:to_s).uniq
    end

    # The saved files' links; nil without an LDP; {'error'} if saving failed.
    def save(full, publication)
      return unless LdpStore.configured?

      Publication.new(**publication, banks: full['banks']).publish(full).transform_keys(&:to_s)
    rescue Http::Error => e
      { 'error' => "The results could not be saved (#{e.message}); the answer above is still valid." }
    end
  end
end
