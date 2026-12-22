require_relative '../core/http'

module FlairGg
  # FLAIR-GG, the network of Spanish germplasm banks, reached the way any
  # outside client would:
  # - the FLAIR-GG Virtual Platform (VP)'s public HTTP API, for keyword
  #   search and for finding the banks that offer a given data service;
  # - each bank's data service, called directly (as the VP itself does);
  # - the FDP Index's SPARQL endpoint (the Lean FDP Index; open, no token).
  #
  # Settings (environment):
  # - FLAIR_GG_VP_URL: the VP, default https://vp.linkeddata.systems/flair-gg-vp-server
  # - FLAIR_GG_INDEX_SPARQL: default https://germplasm.linkeddata.systems/sparql
  # - FLAIR_GG_INDEX_TOKEN: optional bearer token, sent only when set (the old
  #   reference-implementation index needed one; the Lean FDP Index does not).
  module Client
    DEFAULT_VP = 'https://vp.linkeddata.systems/flair-gg-vp-server'.freeze
    DEFAULT_INDEX_SPARQL = 'https://germplasm.linkeddata.systems/sparql'.freeze

    APP_ONTOLOGY = 'https://w3id.org/flair-gg-app/flair-gg-application-ontology.owl#'.freeze
    IUCN_CATEGORIZATION = "#{APP_ONTOLOGY}IUCN_categorization".freeze
    COORDINATES_BY_SPECIES = "#{APP_ONTOLOGY}Coordinates_by_species".freeze

    SPARQL_LIMIT = 100

    module_function

    def vp_url
      ENV.fetch('FLAIR_GG_VP_URL', '').strip.then { |u| u.empty? ? DEFAULT_VP : u }.chomp('/')
    end

    def index_sparql_url
      ENV.fetch('FLAIR_GG_INDEX_SPARQL', '').strip.then { |u| u.empty? ? DEFAULT_INDEX_SPARQL : u }
    end

    def index_token
      ENV.fetch('FLAIR_GG_INDEX_TOKEN', '').strip
    end

    # Always true since the network moved to the Lean FDP Index (open SPARQL,
    # 2026-12-22). Kept so the tool can be switched off again in one place.
    def sparql_configured?
      !index_sparql_url.empty?
    end

    # Resources (catalogs, datasets, data services...) whose title,
    # description or keywords contain +keyword+, case-insensitively.
    # @return [Array<Hash>] the VP's own records: source, contact, resource,
    #   title, type, icon, typetag
    def keyword_search(keyword)
      Http.get_json("#{vp_url}/keyword-search", { keyword: keyword })
    end

    # The endpoints of every bank data service of one type, as the VP's
    # service discovery finds them, so new or moved banks are picked up.
    # @param type_uri [String] a FLAIR-GG application ontology service type
    # @return [Array<String>]
    def service_endpoints(type_uri)
      Array(Http.get_json("#{vp_url}/retrieve-services", { services: type_uri })['services'])
        .map { |service| service['endpoint'] }.compact.uniq
    end

    # Calls every bank offering +type_uri+ and collects the answers, keyed
    # by endpoint. One dead or misbehaving bank never sinks the whole call:
    # its value is {error: "..."} instead.
    # @yieldparam endpoint [String]
    # @yieldreturn [Object] that bank's answer
    # @return [Hash{String => Object}]
    def each_bank(type_uri)
      service_endpoints(type_uri).to_h do |endpoint|
        [endpoint, begin
          yield endpoint
        rescue StandardError => e
          { error: e.message }
        end]
      end
    end

    # @return [String] one bank service's raw response body
    def fetch(endpoint, params = {}, accept: '*/*')
      Http.get_text(endpoint, params, accept: accept)
    end

    # Runs a read-only SELECT query against the FDP Index. A LIMIT is added
    # (SPARQL_LIMIT) when the query has none.
    # @return [Array<Hash{String => String}>] one hash per result row
    # @raise [ArgumentError] if the query is not a SELECT
    def sparql(query)
      query = query.to_s.strip
      raise ArgumentError, 'Only SELECT queries are supported' unless select?(query)

      query = "#{query} LIMIT #{SPARQL_LIMIT}" unless query.match?(/\bLIMIT\s+\d+\b/i)
      headers = { 'Accept' => 'application/sparql-results+json' }
      headers['Authorization'] = "Bearer #{index_token}" unless index_token.empty?
      body = Http.post_form(index_sparql_url, { query: query }, headers: headers)
      Array(body.dig('results', 'bindings')).map { |row| row.transform_values { |cell| cell['value'].to_s } }
    end

    # Only PREFIX declarations may come before SELECT (the VP's own rule).
    def select?(query)
      query.match?(/\A(?:PREFIX\s+\S*:\s*<[^>]*>\s*)*SELECT\b/i)
    end
  end
end
