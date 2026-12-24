require_relative '../core/tool'
require_relative 'client'

module FlairGg
  module Tools
    # Keyword search over the FLAIR-GG network, through the VP's own search.
    # Same name and output as the VP's tool (0.4.9).
    class KeywordSearch < Mcp::Tool
      tool_name 'keyword_search'
      title 'FLAIR-GG keyword search'
      summary 'Searches the FLAIR-GG germplasm-bank network for catalogs, datasets and data services whose ' \
              'metadata contains a keyword.'

      description <<~TEXT
        Case-insensitive; matches titles, descriptions and keywords. Returns basic resource info only (no contact/curator details) - for "who do I contact" questions or anything else beyond a simple keyword match, use sparql_query instead, if this server offers it.

        Returns a JSON array, one object per matching resource: resource (its URL), title, type (DCAT class URI), typetag (catalog, dataset, distribution, dataservice...), source and contact (often empty).
      TEXT

      param :keyword, required: true, type: 'string', description: 'The term to search for, e.g. "Narcissus"'

      example 'One genus', keyword: 'Narcissus'

      def self.run(args)
        Client.keyword_search(args['keyword'].to_s.strip)
      rescue Http::Error => e
        raise Mcp::SourceError, "The FLAIR-GG Virtual Platform is not answering properly (#{e.message}). " \
                                'Try again later.'
      end
    end
  end
end
