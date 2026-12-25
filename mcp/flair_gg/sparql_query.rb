require_relative '../core/answer_budget'
require_relative '../core/tool'
require_relative 'client'

module FlairGg
  module Tools
    # Read-only SPARQL over the FDP Index (the Lean FDP Index, open to all).
    # Same name and wording as the VP's tool (0.4.9); since 0.2.6 the rows
    # are bounded (Mcp::AnswerBudget.list).
    class SparqlQuery < Mcp::Tool
      tool_name 'sparql_query'
      title 'FLAIR-GG SPARQL query'
      summary '[EXPERIMENTAL] Runs a read-only SPARQL SELECT query on the FLAIR-GG FDP Index, ' \
              'for what keyword_search cannot answer.'

      description <<~TEXT
        The FDP Index is the same live network of FAIR Data Points that keyword_search searches. Use this for anything keyword_search can't answer - counting, grouping, filtering on dates or specific properties, contact/curator lookups, or combining several conditions in one query. SELECT only: no ASK, CONSTRUCT, DESCRIBE, or updates. Returns {"rows": [...], "total", "shown", "notes"}: rows has one object per SPARQL result row, string-valued; total is how many rows the query gave. A LIMIT is added automatically (default 100) if you don't include one. If the rows would make the answer too long (over about #{Mcp::AnswerBudget::MAX_TOKENS} tokens), only the first ones are shown and notes says so: tell the user, and use COUNT, a smaller LIMIT, or LIMIT with OFFSET to page through the rest.

        IMPORTANT for "who do I contact" / curator / ownership questions: run Example 4 below BEFORE giving up or searching the web. If it returns no contact for a resource, that means the DCAT record genuinely has none registered - it is not a tool failure. In that case, tell the user the record has no contact on file, then proactively do a normal web search for the owning institution's name (returned by this query) to find an official contact page - do not ask the user's permission first, and do not stop at "the record doesn't have this." Clearly label anything found via web search as unverified/external, separate from the authoritative DCAT data.

        Key namespaces:
          PREFIX fdp: <https://w3id.org/fdp/fdp-o#>
          PREFIX ejp: <https://w3id.org/ejp-rd/vocabulary#>
          PREFIX dcat: <http://www.w3.org/ns/dcat#>
          PREFIX dcterms: <http://purl.org/dc/terms/>
          PREFIX foaf: <http://xmlns.com/foaf/0.1/>
          PREFIX vcard: <http://www.w3.org/2006/vcard/ns#>

        A resource is publicly discoverable only if it has:
          ?resource ejp:vpConnection ejp:VPDiscoverable .

        Example 1 - list discoverable FAIR Data Points with their titles:
          PREFIX fdp: <https://w3id.org/fdp/fdp-o#>
          PREFIX ejp: <https://w3id.org/ejp-rd/vocabulary#>
          PREFIX dcterms: <http://purl.org/dc/terms/>
          SELECT ?resource ?title WHERE {
            ?resource a fdp:FAIRDataPoint ;
              dcterms:title ?title ;
              ejp:vpConnection ejp:VPDiscoverable .
          }

        Example 2 - keyword search over title/description/keyword fields:
          PREFIX dc: <http://purl.org/dc/terms/>
          PREFIX dcat: <http://www.w3.org/ns/dcat#>
          SELECT DISTINCT ?resource ?kw WHERE {
            VALUES ?searchfields { dc:title dc:description dc:keyword dcat:keyword }
            ?resource ?searchfields ?kw .
            FILTER(CONTAINS(LCASE(str(?kw)), LCASE("wheat")))
          }

        Example 3 - count data services of a given ontology type:
          PREFIX dcat: <http://www.w3.org/ns/dcat#>
          PREFIX dcterms: <http://purl.org/dc/terms/>
          SELECT (COUNT(?s) AS ?count) WHERE {
            ?s a dcat:DataService ;
              dcterms:type <http://edamontology.org/operation_3436> .
          }

        Example 4 - contact/curator lookup for banks matching a keyword (combine with Example 2's FILTER to scope to a topic, as shown here for "wheat"):
          PREFIX fdp: <https://w3id.org/fdp/fdp-o#>
          PREFIX dc: <http://purl.org/dc/terms/>
          PREFIX dcat: <http://www.w3.org/ns/dcat#>
          PREFIX vcard: <http://www.w3.org/2006/vcard/ns#>
          SELECT DISTINCT ?resource ?title ?contact WHERE {
            VALUES ?searchfields { dc:title dc:description dc:keyword dcat:keyword }
            ?resource ?searchfields ?kw ;
                      dc:title ?title .
            FILTER(CONTAINS(LCASE(str(?kw)), LCASE("wheat")))
            OPTIONAL {
              ?resource dcat:contactPoint ?c .
              ?c vcard:url ?contact .
            }
          }
      TEXT

      param :query, required: true, type: 'string',
                    description: 'A read-only SPARQL 1.1 SELECT query (see the tool description for namespaces ' \
                                 'and examples)'

      example 'FAIR Data Points and their titles', query: <<~SPARQL
        PREFIX fdp: <https://w3id.org/fdp/fdp-o#>
        PREFIX ejp: <https://w3id.org/ejp-rd/vocabulary#>
        PREFIX dcterms: <http://purl.org/dc/terms/>
        SELECT ?resource ?title WHERE {
          ?resource a fdp:FAIRDataPoint ;
            dcterms:title ?title ;
            ejp:vpConnection ejp:VPDiscoverable .
        }
      SPARQL

      def self.available?
        Client.sparql_configured?
      end

      def self.run(args)
        Mcp::AnswerBudget.list('rows', Client.sparql(args['query']),
                               'use COUNT, a smaller LIMIT, or LIMIT with OFFSET to see the rest')
      rescue ArgumentError => e
        raise Mcp::ToolError, e.message
      rescue Http::Error => e
        raise Mcp::SourceError, "The FDP Index rejected or failed the query (#{e.message}). If the query is " \
                                'valid SPARQL, the Index may be down: try again later.'
      end
    end
  end
end
