require_relative '../spec_helper'

# The FLAIR-GG tools, with the VP, the banks and the FDP Index stubbed over
# HTTP. The scenarios are the VP's own (spec/mcp_routes_spec.rb, 0.4.9),
# now reached through the VP's public API instead of its internals.
RSpec.describe 'FLAIR-GG tools' do
  let(:vp) { FlairGg::Client::DEFAULT_VP }
  let(:index) { FlairGg::Client::DEFAULT_INDEX_SPARQL }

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
      expect(data('keyword_search', { 'keyword' => ' Narcissus ' })).to eq([JSON.parse(hit.to_json)])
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
      expect(data('keyword_search', { 'keyword' => 'x' })).to eq([])
    ensure
      ENV.delete('FLAIR_GG_VP_URL')
    end
  end

  describe 'iucn_endangerment_status' do
    it 'returns raw per-bank bodies, tolerating one failure' do
      stub_banks(FlairGg::Client::IUCN_CATEGORIZATION, %w[http://a.example.org/iucn http://b.example.org/iucn])
      stub_request(:get, 'http://a.example.org/iucn').with(headers: { 'Accept' => '*/*' }).to_return(body: 'raw a')
      stub_request(:get, 'http://b.example.org/iucn').to_timeout
      content = data('iucn_endangerment_status')
      expect(content['http://a.example.org/iucn']).to eq('raw a')
      expect(content['http://b.example.org/iucn']).to eq('error' => 'b.example.org did not answer (Net::OpenTimeout)')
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

      content = data('species_location', { 'species_name' => '  Crambe ' })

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
      expect(data('sparql_query', { 'query' => 'SELECT * WHERE { ?s ?p ?o }' })).to eq([])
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
          .to eq([{ 's' => 'https://a.example.org/x', 'n' => '42' }])
      end

      it 'keeps a LIMIT the query already has' do
        stub_request(:post, index).with(body: { query: 'SELECT * WHERE { ?s ?p ?o } LIMIT 5' })
                                  .to_return(body: { results: { bindings: [] } }.to_json)
        expect(data('sparql_query', { 'query' => 'SELECT * WHERE { ?s ?p ?o } LIMIT 5' })).to eq([])
      end

      it 'refuses anything but SELECT, before reaching the Index' do
        expect(call('sparql_query', { 'query' => 'DELETE WHERE { ?s ?p ?o }' }))
          .to eq([true, 'Error: Only SELECT queries are supported'])
      end

      it 'accepts PREFIX declarations before SELECT' do
        stub_request(:post, index).to_return(body: { results: { bindings: [] } }.to_json)
        expect(data('sparql_query', { 'query' => "PREFIX x: <http://x/>\nSELECT * WHERE { ?s ?p ?o }" })).to eq([])
      end

      it 'says the Index failed when it rejects the query' do
        stub_request(:post, index).to_return(status: 400, body: 'Parse error')
        error, text = call('sparql_query', { 'query' => 'SELECT * WHERE { ?s ?p ?o }' })
        expect(error).to be(true)
        expect(text).to include('The FDP Index rejected or failed the query', 'HTTP 400')
      end
    end
  end
end
