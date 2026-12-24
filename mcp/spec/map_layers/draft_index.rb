require 'sparql'
require 'rdf/turtle'

# The catalogue's real SPARQL queries, answered from the real draft records
# (map-layers-fdp-draft/catalog.ttl) by an in-memory SPARQL engine standing
# in for the FDP Index. So these specs check the queries, the draft records
# and the regrouping in Ruby together.
module DraftIndex
  DRAFT = File.expand_path('../../../map-layers-fdp-draft/catalog.ttl', __dir__)
  BASE = 'https://wilkinsonlab.github.io/germplasm-net-map-layers/fdp/catalogs/catalog.ttl#'.freeze

  def self.repository
    @repository ||= RDF::Repository.load(DRAFT, format: :ttl)
  end

  # The SPARQL 1.1 JSON results the index would send for this query.
  def self.answer(query)
    solutions = SPARQL.execute(query, repository)
    { head: { vars: solutions.variable_names.map(&:to_s) },
      results: { bindings: solutions.map { |s| s.to_h.transform_values { |v| { value: v.to_s } } } } }.to_json
  end

  def self.stub(spec)
    spec.stub_request(:post, GermplasmIndex::DEFAULT_SPARQL)
        .to_return { |request| { body: answer(URI.decode_www_form(request.body).to_h['query']) } }
  end
end
