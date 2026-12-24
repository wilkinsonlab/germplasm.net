require 'tmpdir'
require_relative '../spec_helper'

RSpec.describe MapLayers::Fetcher do
  let(:url) { 'https://maps.example.org/layers/squares.json.zip' }
  let(:zip_bytes) { File.binread(File.expand_path('../fixtures/map_layers/squares.json.zip', __dir__)) }
  let(:t0) { Time.utc(2026, 12, 24, 10, 0, 0) }

  around do |example|
    Dir.mktmpdir do |dir|
      with_env('MAP_LAYERS_CACHE' => dir, 'MAP_LAYERS_REVALIDATE_HOURS' => nil, 'MAP_LAYERS_MAX_MB' => nil) do
        example.run
      end
    end
  end

  def publisher_has_the_file
    stub_request(:get, url).to_return(body: zip_bytes, headers: { 'Last-Modified' => 'Wed, 08 Jan 2025 08:14:42 GMT',
                                                                  'ETag' => '"v1"' })
  end

  it 'downloads a file once, and records the version it got' do
    publisher_has_the_file
    download = described_class.fetch(url, now: t0)
    expect(File.binread(download.path)).to eq(zip_bytes)
    expect(download.to_h).to include(url: url, retrieved: '2026-12-24T10:00:00Z', etag: '"v1"',
                                     last_modified: 'Wed, 08 Jan 2025 08:14:42 GMT', stale: false)
  end

  it 'reuses the copy without asking the publisher within the revalidation window' do
    stub = publisher_has_the_file
    described_class.fetch(url, now: t0)
    described_class.fetch(url, now: t0 + (23 * 3600))
    expect(stub).to have_been_requested.once
  end

  it 'asks "changed since?" after the window, and keeps the copy on 304' do
    publisher_has_the_file
    described_class.fetch(url, now: t0)
    check = stub_request(:get, url).with(headers: { 'If-None-Match' => '"v1"',
                                                    'If-Modified-Since' => 'Wed, 08 Jan 2025 08:14:42 GMT' })
                                   .to_return(status: 304)
    download = described_class.fetch(url, now: t0 + (25 * 3600))
    expect(check).to have_been_requested
    expect(download.retrieved).to eq('2026-12-24T10:00:00Z')
    expect(File.binread(download.path)).to eq(zip_bytes)
  end

  it 'replaces the copy when the publisher has a new version' do
    publisher_has_the_file
    described_class.fetch(url, now: t0)
    stub_request(:get, url).to_return(body: 'new version', headers: { 'ETag' => '"v2"' })
    download = described_class.fetch(url, now: t0 + (25 * 3600))
    expect([File.read(download.path), download.etag, download.retrieved])
      .to eq(['new version', '"v2"', '2026-12-25T11:00:00Z'])
  end

  it 'falls back to the copy, and says so, when the publisher is down' do
    publisher_has_the_file
    described_class.fetch(url, now: t0)
    stub_request(:get, url).to_return(status: 503, body: 'no healthy upstream')
    download = described_class.fetch(url, now: t0 + (25 * 3600))
    expect(download.stale).to be(true)
    expect(download.problem).to include('HTTP 503')
    expect(File.binread(download.path)).to eq(zip_bytes)
  end

  it 'fails when the publisher is down and there is no copy' do
    stub_request(:get, url).to_raise(Errno::ECONNREFUSED)
    expect { described_class.fetch(url, now: t0) }.to raise_error(Http::Unavailable, /did not answer/)
  end

  it 'refuses a file over the size limit and leaves nothing behind' do
    with_env('MAP_LAYERS_MAX_MB' => '0') do
      publisher_has_the_file
      expect { described_class.fetch(url, now: t0) }.to raise_error(Http::Error, /more than this server accepts/)
      expect(Dir.children(described_class.cache_dir)).to eq([])
    end
  end

  it 'follows a redirect to the file' do
    stub_request(:get, url).to_return(status: 302, headers: { 'Location' => 'https://cdn.example.org/s.zip' })
    stub_request(:get, 'https://cdn.example.org/s.zip').to_return(body: zip_bytes)
    expect(File.binread(described_class.fetch(url, now: t0).path)).to eq(zip_bytes)
  end

  it 'extracts a zip member once, and reuses it' do
    publisher_has_the_file
    download, path = described_class.member(url, 'Squares.geojson', now: t0)
    expect(download.url).to eq(url)
    expect(File.read(path)).to include('"Holey"')
    expect(described_class.member(url, 'Squares.geojson', now: t0).last).to eq(path)
  end

  it 'names the members when the one asked for is missing' do
    publisher_has_the_file
    expect { described_class.member(url, 'Es_Lic.shp', now: t0) }
      .to raise_error(ArgumentError, %r{Es_Lic.shp is not in .*layers/Squares.geojson, README.txt})
  end
end
