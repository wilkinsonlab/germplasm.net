require_relative '../core/tool'
require_relative 'client'
require_relative 'reference_notebooks'

module FlairGg
  module Tools
    # The raw IUCN category lookup, from every bank offering it. Same name,
    # wording and output as the VP's tool (0.4.9).
    class IucnEndangermentStatus < Mcp::Tool
      tool_name 'iucn_endangerment_status'
      title 'IUCN categories held by FLAIR-GG banks'
      summary 'Gets the IUCN Red List categories that every FLAIR-GG germplasm bank currently lists for its ' \
              'species. No parameters.'

      description <<~TEXT
        Executes the raw IUCN Red List endangerment-category lookup against every live IUCN_categorization data service currently discoverable in the FLAIR-GG network. Providers are found via the VP's own service discovery (not a hand-written SPARQL query), so newly added or relocated providers are picked up automatically.

        This is a fixed lookup - takes no parameters - each matching provider returns whatever IUCN-categorized records it currently has.

        Returns a JSON object keyed by provider endpoint URL. Each value is that provider's raw response body, or {"error": "..."} if that one provider failed to respond - other providers still return normally.

        #{ReferenceNotebooks.hint('iucn_categorization.ipynb')}
      TEXT

      def self.run(_args)
        Client.each_bank(Client::IUCN_CATEGORIZATION) { |endpoint| Client.fetch(endpoint) }
      rescue Http::Error => e
        raise Mcp::SourceError, "The FLAIR-GG Virtual Platform could not list the banks (#{e.message}). " \
                                'Try again later.'
      end
    end
  end
end
