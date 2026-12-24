require 'sparql'
require 'rdf/turtle'

# The catalogue's real SPARQL queries, answered from a copy of the published
# layer records (spec/fixtures/map_layers/published_catalog.ttl, from
# Germplasm-NET/germplasm-net-map-layers) by an in-memory SPARQL engine
# standing in for the FDP Index. So these specs check the queries, the
# records and the regrouping in Ruby together.
module DraftIndex
  DRAFT = File.expand_path('../fixtures/map_layers/published_catalog.ttl', __dir__)
  BASE = 'https://raw.githubusercontent.com/Germplasm-NET/germplasm-net-map-layers/main/fdp/catalogs/catalog.ttl#'.freeze

  # The draft records, plus any test-only records (Turtle files) given.
  def self.repository(extra = [])
    @repositories ||= {}
    @repositories[extra] ||= RDF::Repository.load(DRAFT, format: :ttl).tap do |repository|
      extra.each { |file| repository.load(file, format: :ttl) }
    end
  end

  # The SPARQL 1.1 JSON results the index would send for this query.
  def self.answer(query, extra = [])
    solutions = SPARQL.execute(query, repository(extra))
    { head: { vars: solutions.variable_names.map(&:to_s) },
      results: { bindings: solutions.map { |s| s.to_h.transform_values { |v| { value: v.to_s } } } } }.to_json
  end

  def self.stub(spec, extra: [])
    spec.stub_request(:post, GermplasmIndex::DEFAULT_SPARQL)
        .to_return { |request| { body: answer(URI.decode_www_form(request.body).to_h['query'], extra) } }
  end
end
