require_relative '../spec_helper'

# The FLAIR-GG tools, with the VP, the banks and the FDP Index stubbed over
# HTTP. The scenarios are the VP's own (spec/mcp_routes_spec.rb, 0.4.9),
# now reached through the VP's public API instead of its internals.
RSpec.describe 'FLAIR-GG tools' do
  let(:vp) { FlairGg::Client::DEFAULT_VP }
  let(:index) { GermplasmIndex::DEFAULT_SPARQL }

  def call(name, arguments)
    result = Mcp::Server.handle({ 'jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
                                  'params' => { 'name' => name, 'arguments' => arguments } })[:result]
    [result[:isError], result[:content].first[:text]]
  end

  def data(name, arguments = {})
    error, text = call(name, arguments)
    raise "tool error: #{text}" if error

    JSON.parse(text)
  end

  def stub_banks(type, endpoints)
    stub_request(:get, "#{vp}/retrieve-services")
      .with(query: { services: type })
      .to_return(body: { services: endpoints.map { |e| { endpoint: e, verified: true } } }.to_json)
  end

  describe 'keyword_search' do
    it 'returns the VP search results as they are' do
      hit = { source: '', contact: '', resource: 'https://jbo.example.org/dataset/1', title: 'JBO October 2025',
              type: 'http://www.w3.org/ns/dcat#Dataset', icon: 'dataset.svg', typetag: 'dataset' }
      stub_request(:get, "#{vp}/keyword-search").with(query: { keyword: 'Narcissus' },
                                                      headers: { 'Accept' => 'application/json' })
                                                .to_return(body: [hit].to_json)
      expect(data('keyword_search', { 'keyword' => ' Narcissus ' }))
        .to eq('results' => [JSON.parse(hit.to_json)], 'total' => 1, 'shown' => 1, 'notes' => [])
    end

    it 'shows only as many results as fit the size budget, and says how many there are' do
      stub_const('Mcp::AnswerBudget::MAX_CHARS', 1_300)
      hits = (1..20).map { |i| { resource: "https://bank.example.org/dataset/#{i}", title: "Dataset #{i}" } }
      stub_request(:get, "#{vp}/keyword-search").with(query: { keyword: 'bank' }).to_return(body: hits.to_json)
      answer = data('keyword_search', { 'keyword' => 'bank' })
      expect(answer['total']).to eq(20)
      expect(answer['shown']).to eq(answer['results'].size).and be < 20
      expect(JSON.generate(answer).size).to be <= 1_300
      expect(answer['notes'].first).to include("#{20 - answer['shown']} of 20 left out", 'more specific keyword')
    end

    it 'says the VP is down when it does not answer' do
      stub_request(:get, "#{vp}/keyword-search").with(query: hash_including({})).to_timeout
      error, text = call('keyword_search', { 'keyword' => 'x' })
      expect(error).to be(true)
      expect(text).to include('FLAIR-GG Virtual Platform is not answering')
    end

    it 'uses FLAIR_GG_VP_URL when set' do
      ENV['FLAIR_GG_VP_URL'] = 'http://vp.test/flair-gg-vp-server/'
      stub_request(:get, 'http://vp.test/flair-gg-vp-server/keyword-search?keyword=x').to_return(body: '[]')
      expect(data('keyword_search', { 'keyword' => 'x' })['results']).to eq([])
    ensure
      ENV.delete('FLAIR_GG_VP_URL')
    end
  end

  describe 'iucn_endangerment_status' do
    let(:iucn_a) do
      "plant_scientificName,IUCN_endangerment_category\n" \
        "Crambe scaberrima,http://rs.gbif.org/vocabulary/iucn/threat_status/VU\n" \
        "Arabis soyeri,http://rs.gbif.org/vocabulary/iucn/threat_status/EN\n" \
        "Descurainia lemsii,http://rs.gbif.org/vocabulary/iucn/threat_status/VU\n"
    end

    it 'reads each bank\'s CSV into rows with counts per category, tolerating one failure' do
      stub_banks(FlairGg::Client::IUCN_CATEGORIZATION, %w[http://a.example.org/iucn http://b.example.org/iucn])
      stub_request(:get, 'http://a.example.org/iucn').with(headers: { 'Accept' => '*/*' }).to_return(body: iucn_a)
      stub_request(:get, 'http://b.example.org/iucn').to_timeout
      answer = data('iucn_endangerment_status')
      expect(answer['summary']).to eq('banks_asked' => 2, 'banks_answered' => 1, 'banks_failed' => 1,
                                      'species' => 3, 'by_category' => { 'EN' => 1, 'VU' => 2 })
      bank_a = answer['banks']['http://a.example.org/iucn']
      expect(bank_a).to include('species' => 3, 'by_category' => { 'EN' => 1, 'VU' => 2 })
      expect(bank_a['rows'].first).to eq('plant_scientificName' => 'Crambe scaberrima',
                                         'IUCN_endangerment_category' =>
                                           'http://rs.gbif.org/vocabulary/iucn/threat_status/VU')
      expect(answer['banks']['http://b.example.org/iucn']).to eq('error' => 'b.example.org did not answer ' \
                                                                            '(Net::OpenTimeout)')
      expect([answer['notes'], answer['files']]).to eq([[], nil])
    end

    it 'saves every row and keeps its answer within the size budget, with complete counts' do
      stub_const('Mcp::AnswerBudget::MAX_CHARS', 2_000)
      stub_banks(FlairGg::Client::IUCN_CATEGORIZATION, %w[http://a.example.org/iucn])
      lines = (1..40).map { |i| "Species #{i},http://rs.gbif.org/vocabulary/iucn/threat_status/VU\n" }
      many = "plant_scientificName,IUCN_endangerment_category\n#{lines.join}"
      stub_request(:get, 'http://a.example.org/iucn').to_return(body: many)
      saved = {}
      stub_request(:put, %r{\Ahttp://ldp\.test/DAV/home/flair/})
        .to_return { |req| saved[req.uri.path.split('.').last] = req.body and { status: 201 } }
      answer = with_env('LDP_HOST' => 'http://ldp.test', 'LDP_USERNAME' => 'flair', 'LDP_PASSWORD' => 'x') do
        data('iucn_endangerment_status')
      end

      bank = answer['banks']['http://a.example.org/iucn']
      expect(bank['species']).to eq(40)
      expect(bank['rows'].size + bank['rows_not_shown']).to eq(40)
      expect(JSON.generate(answer).size).to be <= 2_000
      expect(answer['notes'].first).to include('left out', 'files.records_csv')
      expect(saved['csv'].lines.size).to eq(41)
      expect(saved['csv'].lines.first).to eq("bank,plant_scientificName,IUCN_endangerment_category\n")
      expect(JSON.parse(saved['json'])['banks']['http://a.example.org/iucn']['rows'].size).to eq(40)
      expect(saved['trig']).to include('http://a.example.org/iucn')
      expect(answer['files']['records_csv']).to eq("http://ldp.test/DAV/home/flair/#{answer['files']['key']}.csv")
    end

    it 'says the VP is down when it cannot list the banks' do
      stub_request(:get, "#{vp}/retrieve-services").with(query: hash_including({})).to_return(status: 502)
      error, text = call('iucn_endangerment_status', {})
      expect(error).to be(true)
      expect(text).to include('could not list the banks', 'HTTP 502')
    end
  end

  describe 'species_location' do
    it 'forwards the species name and adds decimal coordinates per bank' do
      endpoints = %w[http://a.example.org/species_location http://b.example.org/species_location
                     http://c.example.org/species_location]
      stub_banks(FlairGg::Client::COORDINATES_BY_SPECIES, endpoints)
      csv_a = "scientific_name,accession_number,latitude,longitude\r\n" \
              "Crambe scaberrima,2196.0,2822--N,01650--W\r\n" \
              "Crambe scaberrima,3113.0,4490257.06,506296.77\r\n"
      stub_request(:get, 'http://a.example.org/species_location?speciesname=Crambe')
        .with(headers: { 'Accept' => 'text/csv' }).to_return(body: csv_a)
      stub_request(:get, 'http://b.example.org/species_location?speciesname=Crambe').to_timeout
      stub_request(:get, 'http://c.example.org/species_location?speciesname=Crambe')
        .to_return(body: '<html>Bad gateway</html>')

      answer = data('species_location', { 'species_name' => '  Crambe ' })
      expect(answer['summary']).to eq('banks_asked' => 3, 'banks_answered' => 1, 'banks_failed' => 2,
                                      'records' => 2, 'without_coordinates' => 1)
      expect(answer['species_name']).to eq('Crambe')
      content = answer['banks']

      bank_a = content['http://a.example.org/species_location']
      expect(bank_a['records']).to eq(2)
      expect(bank_a['without_coordinates']).to eq(1)
      expect(bank_a['rows'].first).to include('accession_number' => '2196.0', 'latitude' => '2822--N',
                                              'decimal_latitude' => 28.366667, 'decimal_longitude' => -16.833333,
                                              'coordinate_format' => 'mcpd_dm')
      expect(bank_a['rows'].last).to include('decimal_latitude' => nil, 'coordinate_format' => 'utm_unknown_zone')
      expect(content['http://b.example.org/species_location']['error']).to include('did not answer')
      expect(content['http://c.example.org/species_location']['error']).to include('Unexpected response')
    end

    it 'refuses a blank species name' do
      expect(call('species_location', { 'species_name' => '   ' }))
        .to eq([true, 'Error: Missing required argument(s): species_name.'])
    end
  end

  describe 'sparql_query' do
    def listed?
      Mcp::Server.handle({ 'jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/list' })[:result][:tools]
                 .any? { |t| t[:name] == 'sparql_query' }
    end

    it 'is offered without a token, and sends no Authorization header (the Lean FDP Index is open)' do
      expect(listed?).to be(true)
      stub = stub_request(:post, index)
             .with { |req| !req.headers.key?('Authorization') }
             .to_return(body: { results: { bindings: [] } }.to_json)
      expect(data('sparql_query', { 'query' => 'SELECT * WHERE { ?s ?p ?o }' })['rows']).to eq([])
      expect(stub).to have_been_requested
    end

    context 'with an Index token' do
      before { ENV['FLAIR_GG_INDEX_TOKEN'] = 'index-token' }
      after { ENV.delete('FLAIR_GG_INDEX_TOKEN') }

      it 'adds a LIMIT, sends the token and returns string-valued rows' do
        stub_request(:post, index)
          .with(body: { query: 'SELECT ?s ?n WHERE { ?s ?p ?n } LIMIT 100' },
                headers: { 'Authorization' => 'Bearer index-token', 'Accept' => 'application/sparql-results+json' })
          .to_return(body: { results: { bindings: [{ s: { type: 'uri', value: 'https://a.example.org/x' },
                                                     n: { type: 'literal', value: '42' } }] } }.to_json)
        expect(data('sparql_query', { 'query' => 'SELECT ?s ?n WHERE { ?s ?p ?n }' }))
          .to eq('rows' => [{ 's' => 'https://a.example.org/x', 'n' => '42' }], 'total' => 1, 'shown' => 1,
                 'notes' => [])
      end

      it 'keeps a LIMIT the query already has' do
        stub_request(:post, index).with(body: { query: 'SELECT * WHERE { ?s ?p ?o } LIMIT 5' })
                                  .to_return(body: { results: { bindings: [] } }.to_json)
        expect(data('sparql_query', { 'query' => 'SELECT * WHERE { ?s ?p ?o } LIMIT 5' })['rows']).to eq([])
      end

      it 'refuses anything but SELECT, before reaching the Index' do
        expect(call('sparql_query', { 'query' => 'DELETE WHERE { ?s ?p ?o }' }))
          .to eq([true, 'Error: Only SELECT queries are supported'])
      end

      it 'accepts PREFIX declarations before SELECT' do
        stub_request(:post, index).to_return(body: { results: { bindings: [] } }.to_json)
        expect(data('sparql_query', { 'query' => "PREFIX x: <http://x/>\nSELECT * WHERE { ?s ?p ?o }" })['rows'])
          .to eq([])
      end

      it 'says the Index failed when it rejects the query' do
        stub_request(:post, index).to_return(status: 400, body: 'Parse error')
        error, text = call('sparql_query', { 'query' => 'SELECT * WHERE { ?s ?p ?o }' })
        expect(error).to be(true)
        expect(text).to include('The FDP Index rejected or failed the query', 'HTTP 400')
      end
    end
  end

  # Claude (claude.ai, 2026-12-25) pointed out that the reference-notebook hint told an agent whose fetch
  # tool is restricted to try another tool with broader network access: an invitation to work around
  # its client's limits. A description may point at the notebook, never around a limit.
  describe 'reference notebook hint' do
    [FlairGg::Tools::SpeciesLocation, FlairGg::Tools::IucnEndangermentStatus].each do |tool|
      it "#{tool.tool_name} names its notebook and does not send the agent around its limits" do
        text = tool.full_description
        expect(text).to include('raw.githubusercontent.com/wilkinsonlab/FLAIR-GG-Analytics', 'optional')
        expect(text).not_to match(/allowlist|outbound|different tool|another tool with/i)
      end
    end
  end
end
