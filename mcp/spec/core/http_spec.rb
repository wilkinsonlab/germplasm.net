require_relative '../spec_helper'

RSpec.describe Http do
  it 'follows redirects on GET, as the w3id.org bank addresses need' do
    stub_request(:get, 'https://w3id.org/bank/sparql?query=x')
      .to_return(status: 307, headers: { 'Location' => 'https://bank.example.org/repositories/germplasm?query=x' })
    stub_request(:get, 'https://bank.example.org/repositories/germplasm?query=x').to_return(body: 'a,b')
    expect(described_class.get_text('https://w3id.org/bank/sparql', { query: 'x' })).to eq('a,b')
  end

  it 'gives up after a few redirects' do
    stub_request(:get, 'https://loop.example.org/')
      .to_return(status: 302, headers: { 'Location' => 'https://loop.example.org/' })
    expect { described_class.get_text('https://loop.example.org/') }.to raise_error(Http::Error, /redirected/)
  end

  it 'does not follow a redirect on POST' do
    stub_request(:post, 'https://moved.example.org/').to_return(status: 307, headers: { 'Location' => '/x' })
    expect { described_class.post_json('https://moved.example.org/', {}) }.to raise_error(Http::Error, /HTTP 307/)
  end

  it 'stores a file with PUT and Basic credentials' do
    stub_request(:put, 'https://ldp.example.org/f.csv').with(basic_auth: %w[me pw], body: 'a,b',
                                                             headers: { 'Content-Type' => 'text/csv' })
    expect(described_class.put('https://ldp.example.org/f.csv', 'a,b', content_type: 'text/csv', user: 'me',
                                                                       password: 'pw').code).to eq('200')
  end
end
