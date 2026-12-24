require_relative '../core/http'
require_relative '../core/germplasm_index'

module FlairGg
  # FLAIR-GG, the network of Spanish germplasm banks, reached the way any
  # outside client would:
  # - the FLAIR-GG Virtual Platform (VP)'s public HTTP API, for keyword
  #   search and for finding the banks that offer a given data service;
  # - each bank's data service, called directly (as the VP itself does);
  # - the FDP Index's SPARQL endpoint, through the Germplasm.NET core
  #   ({GermplasmIndex}, in core/sparql.rb, which also documents its settings).
  #
  # Settings (environment):
  # - FLAIR_GG_VP_URL: the VP, default https://vp.linkeddata.systems/flair-gg-vp-server
  module Client
    DEFAULT_VP = 'https://vp.linkeddata.systems/flair-gg-vp-server'.freeze

    APP_ONTOLOGY = 'https://w3id.org/flair-gg-app/flair-gg-application-ontology.owl#'.freeze
    IUCN_CATEGORIZATION = "#{APP_ONTOLOGY}IUCN_categorization".freeze
    COORDINATES_BY_SPECIES = "#{APP_ONTOLOGY}Coordinates_by_species".freeze

    module_function

    def vp_url
      ENV.fetch('FLAIR_GG_VP_URL', '').strip.then { |u| u.empty? ? DEFAULT_VP : u }.chomp('/')
    end

    # Always true since the network moved to the Lean FDP Index (open SPARQL,
    # 2026-12-22). Kept so the tool can be switched off again in one place.
    def sparql_configured?
      GermplasmIndex.configured?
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

    # Runs a read-only SELECT query against the FDP Index ({Sparql.select}:
    # SELECT only, a LIMIT added when there is none).
    # @return [Array<Hash{String => String}>] one hash per result row
    # @raise [ArgumentError] if the query is not a SELECT
    def sparql(query)
      GermplasmIndex.select(query)
    end
  end
end
