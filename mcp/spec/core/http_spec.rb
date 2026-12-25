require 'tmpdir'
require_relative '../spec_helper'

RSpec.describe Http do
  it 'follows redirects on GET, as the w3id.org bank addresses need' do
    stub_request(:get, 'https://w3id.org/bank/sparql?query=x')
      .to_return(status: 307, headers: { 'Location' => 'https://bank.example.org/repositories/germplasm?query=x' })
    stub_request(:get, 'https://bank.example.org/repositories/germplasm?query=x').to_return(body: 'a,b')
    expect(described_class.get_text('https://w3id.org/bank/sparql', { query: 'x' })).to eq('a,b')
  end

  it 'tries a GET again when the service is briefly unable, and gets the answer' do
    stub_request(:get, 'https://flaky.example.org/x').to_return({ status: 503 }, { status: 502 }, { body: 'ok' })
    expect(described_class.get_text('https://flaky.example.org/x')).to eq('ok')
    expect(described_class).to have_received(:pause).with(1).ordered
    expect(described_class).to have_received(:pause).with(2).ordered
  end

  it 'stops after two retries, so a service that is really down fails quickly' do
    stub_request(:get, 'https://down.example.org/x').to_return(status: 503)
    expect { described_class.get_text('https://down.example.org/x') }.to raise_error(Http::Error, /HTTP 503/)
    expect(a_request(:get, 'https://down.example.org/x')).to have_been_made.times(3)
  end

  it 'retries a refused connection, but not a timeout (it already took the whole timeout)' do
    stub_request(:get, 'https://refused.example.org/x').to_raise(Errno::ECONNREFUSED).then.to_return(body: 'ok')
    expect(described_class.get_text('https://refused.example.org/x')).to eq('ok')
    stub_request(:get, 'https://slow.example.org/x').to_timeout
    expect { described_class.get_text('https://slow.example.org/x') }.to raise_error(Http::Unavailable)
    expect(a_request(:get, 'https://slow.example.org/x')).to have_been_made.once
  end

  it 'does not retry an answer that will not change (404), nor a POST' do
    stub_request(:get, 'https://gone.example.org/x').to_return(status: 404)
    expect { described_class.get_text('https://gone.example.org/x') }.to raise_error(Http::Error, /HTTP 404/)
    expect(a_request(:get, 'https://gone.example.org/x')).to have_been_made.once
    stub_request(:post, 'https://down.example.org/p').to_return(status: 503)
    expect { described_class.post_json('https://down.example.org/p', {}) }.to raise_error(Http::Error, /HTTP 503/)
    expect(a_request(:post, 'https://down.example.org/p')).to have_been_made.once
  end

  it 'gives a server 10 s to accept the connection, however long its answer may take' do
    stub_request(:get, 'https://files.example.org/big.zip').to_return(body: 'zipbytes')
    expect(Net::HTTP).to receive(:start)
      .with('files.example.org', 443, hash_including(open_timeout: 10, read_timeout: 120)).and_call_original
    Dir.mktmpdir do |dir|
      described_class.download('https://files.example.org/big.zip', to: File.join(dir, 'big.zip'), timeout: 120)
    end
    stub_request(:get, 'https://api.example.org/x').to_return(body: 'ok')
    expect(Net::HTTP).to receive(:start)
      .with('api.example.org', 443, hash_including(open_timeout: 5, read_timeout: 5)).and_call_original
    described_class.get_text('https://api.example.org/x', timeout: 5)
  end

  it 'retries a download that failed briefly' do
    stub_request(:get, 'https://files.example.org/map.zip').to_return({ status: 504 }, { body: 'zipbytes' })
    Dir.mktmpdir do |dir|
      described_class.download('https://files.example.org/map.zip', to: File.join(dir, 'map.zip'))
      expect(File.read(File.join(dir, 'map.zip'))).to eq('zipbytes')
    end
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
