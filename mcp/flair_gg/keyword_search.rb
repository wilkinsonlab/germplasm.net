require_relative '../core/answer_budget'
require_relative '../core/tool'
require_relative 'client'

module FlairGg
  module Tools
    # Keyword search over the FLAIR-GG network, through the VP's own search.
    # Same name as the VP's tool (0.4.9); since 0.2.6 the results are
    # bounded (Mcp::AnswerBudget.list).
    class KeywordSearch < Mcp::Tool
      tool_name 'keyword_search'
      title 'FLAIR-GG keyword search'
      summary 'Searches the FLAIR-GG germplasm-bank network for catalogs, datasets and data services whose ' \
              'metadata contains a keyword.'

      description <<~TEXT
        Case-insensitive; matches titles, descriptions and keywords. Returns basic resource info only (no contact/curator details) - for "who do I contact" questions or anything else beyond a simple keyword match, use sparql_query instead, if this server offers it.

        Returns {"results": [...], "total", "shown", "notes"}: one object per matching resource: resource (its URL), title, type (DCAT class URI), typetag (catalog, dataset, distribution, dataservice...), source and contact (often empty). total is how many resources matched. If they would make the answer too long (over about #{Mcp::AnswerBudget::MAX_TOKENS} tokens), only the first ones are shown and notes says so: tell the user, and suggest a more specific keyword.
      TEXT

      param :keyword, required: true, type: 'string', description: 'The term to search for, e.g. "Narcissus"'

      example 'One genus', keyword: 'Narcissus'

      def self.run(args)
        Mcp::AnswerBudget.list('results', Client.keyword_search(args['keyword'].to_s.strip),
                               'use a more specific keyword to see the rest')
      rescue Http::Error => e
        raise Mcp::SourceError, "The FLAIR-GG Virtual Platform is not answering properly (#{e.message}). " \
                                'Try again later.'
      end
    end
  end
end
