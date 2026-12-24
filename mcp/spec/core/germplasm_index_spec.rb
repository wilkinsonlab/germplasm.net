require_relative '../spec_helper'

RSpec.describe GermplasmIndex do
  it 'defaults to the Lean FDP Index' do
    with_env('GERMPLASM_INDEX_SPARQL' => nil, 'FLAIR_GG_INDEX_SPARQL' => nil) do
      expect(described_class.sparql_url).to eq('https://germplasm.linkeddata.systems/sparql')
    end
  end

  it 'still honours the FLAIR_GG_ names that deployed compose files use' do
    with_env('GERMPLASM_INDEX_SPARQL' => nil, 'FLAIR_GG_INDEX_SPARQL' => 'https://old.example.org/sparql',
             'GERMPLASM_INDEX_TOKEN' => nil, 'FLAIR_GG_INDEX_TOKEN' => 'old-token') do
      expect(described_class.sparql_url).to eq('https://old.example.org/sparql')
      expect(described_class.token).to eq('old-token')
    end
  end

  it 'prefers the GERMPLASM_ names when both are set' do
    with_env('GERMPLASM_INDEX_SPARQL' => 'https://new.example.org/sparql',
             'FLAIR_GG_INDEX_SPARQL' => 'https://old.example.org/sparql') do
      expect(described_class.sparql_url).to eq('https://new.example.org/sparql')
    end
  end

  it 'runs a SELECT with the given LIMIT when the query has none' do
    with_env('GERMPLASM_INDEX_SPARQL' => 'https://new.example.org/sparql') do
      stub_request(:post, 'https://new.example.org/sparql')
        .with(body: { query: 'SELECT * WHERE { ?s ?p ?o } LIMIT 5000' })
        .to_return(body: { results: { bindings: [{ s: { value: 'x' } }] } }.to_json)
      expect(described_class.select('SELECT * WHERE { ?s ?p ?o }', limit: 5000)).to eq([{ 's' => 'x' }])
    end
  end
end
