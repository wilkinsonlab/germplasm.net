require 'tmpdir'
require 'rdf/trig'
require_relative '../spec_helper'
require_relative 'draft_index'

# Raster layers (grids), read with our geotiff gem: MITECO's precipitation
# through its WCS (the published record; DescribeCoverage is MITECO's real
# answer, GetCoverage a 20 x 20 km tile of the real grid around Madrid), and
# two test-only GeoTIFFs read over HTTP in byte ranges
# (spec/fixtures/map_layers/rasters.ttl). The LDP is an in-memory store.
RSpec.describe 'raster layers' do
  fixtures = File.expand_path('../fixtures/map_layers', __dir__)
  wcs = 'https://gis.miteco.gob.es/geoserver/agua/rechid_precipitacion/wcs'
  ldp = { 'LDP_HOST' => 'http://ldp.test', 'LDP_USERNAME' => 'germplasm', 'LDP_PASSWORD' => 'secret',
          'LDP_FOLDER' => 'DAV/home/germplasm/rasters' }
  let(:folder) { 'http://ldp.test/DAV/home/germplasm/rasters/' }
  let(:store) { {} }

  let(:precipitation) { "#{DraftIndex::BASE}precipitation-es" }
  let(:categories) { 'https://example.test/layers#categories' }
  let(:temperature) { 'https://example.test/layers#temperature' }
  let(:madrid) { { 'id' => 'P1', 'latitude' => 40.42, 'longitude' => -3.70 } }
  let(:west) { { 'id' => 'P2', 'latitude' => 40.35, 'longitude' => -3.80 } }
  let(:guadalajara) { { 'id' => 'P3', 'latitude' => 40.63, 'longitude' => -2.50 } }

  around do |example|
    Dir.mktmpdir do |cache|
      with_env(ldp.merge('MAP_LAYERS_CACHE' => cache)) { example.run }
    end
  end

  before do
    MapLayers::Catalog.clear_cache
    DraftIndex.stub(self, extra: [File.join(fixtures, 'rasters.ttl')])
    stub_request(:put, /\A#{Regexp.escape(folder)}/).to_return do |req|
      store["http://ldp.test#{req.uri.path}"] = req.body
      { status: 201 }
    end
    stub_request(:get, /\A#{Regexp.escape(folder)}/).to_return do |req|
      file = "http://ldp.test#{req.uri.path}"
      store.key?(file) ? { body: store[file] } : { status: 404 }
    end
    stub_request(:get, /\A#{Regexp.escape(wcs)}\?.*request=DescribeCoverage/)
      .to_return(body: File.read(File.join(fixtures, 'miteco_wcs_describe.xml')))
    stub_request(:get, /\A#{Regexp.escape(wcs)}\?.*request=GetCoverage/)
      .to_return(body: File.binread(File.join(fixtures, 'miteco_precipitation_madrid.tif')))
  end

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

  # A file served as a publisher that honours Range requests serves it.
  def serve_in_ranges(url, file)
    body = File.binread(file)
    stub_request(:get, url).to_return do |req|
      from, to = req.headers['Range'].to_s[/bytes=(\d+-\d+)/, 1].split('-').map(&:to_i)
      { status: 206, body: body.byteslice(from..to),
        headers: { 'Content-Range' => "bytes #{from}-#{[to, body.bytesize - 1].min}/#{body.bytesize}",
                   'Last-Modified' => 'Wed, 24 Dec 2026 10:00:00 GMT' } }
    end
  end

  def csv_of(answer) = store[answer['files']['assignments_csv']]

  describe 'map_layers' do
    it 'lists precipitation as usable, through the WCS, giving a value per point' do
      answer = data('map_layers')
      rain = answer['layers'].find { |l| l['layer'] == precipitation }
      expect(rain).to include('usable' => true, 'gives' => 'a value per point')
      expect(rain['formats']).to include('wcs', 'wms')
      expect(answer['usable']).to eq(answer['count'])
      provinces = answer['layers'].find { |l| l['unit_kind'] == 'province' }
      expect(provinces['gives']).to eq('units')
    end
  end

  describe 'a measurement through a WCS (MITECO precipitation)' do
    it "gives each point its cell's value, asking only for the points' area" do
      answer = data('assign_units', { 'layer' => precipitation, 'points' => [madrid, guadalajara] })
      expect(answer['points'].map { |p| [p['id'], p['value'], p['units']] })
        .to eq([['P1', 458, []], ['P3', nil, []]]) # P3 lies outside the fixture tile
      expect(answer['summary']).to include('points' => 2, 'with_value' => 1, 'without_value' => 1, 'units' => [])
      expect(answer['summary']['values']).to include('min' => 458, 'max' => 458, 'median' => 458, 'mean' => 458)
      expect(answer['source']['files'].size).to eq(2)
      expect(answer['source']['files'].last).to include('request=GetCoverage', 'coverageId=agua__rechid_precipitacion')

      url = answer['source']['files'].last
      subset = ->(axis) { url.match(/subset=#{axis}%28([\d.]+)%2C([\d.]+)%29/).captures.map(&:to_f) }
      east = subset.call('E')
      north = subset.call('N')
      # Madrid's and Guadalajara's eastings (440 290, 542 400), each widened by the margin and a cell
      expect(east.first).to be_between(437_000, 440_290)
      expect(east.last).to be_between(542_400, 546_000)
      expect(north.last - north.first).to be < 40_000
    end

    it 'saves the value column and says how the values were read' do
      answer = data('assign_units', { 'layer' => precipitation, 'points' => [madrid, guadalajara] })
      expect(csv_of(answer)).to eq("id,latitude,longitude,unit,label,value\nP1,40.42,-3.7,,,458\n" \
                                   "P3,40.63,-2.5,,,\n")
      graph = RDF::Repository.new << RDF::TriG::Reader.new(store[answer['files']['nanopub']])
      objects = graph.statements.map { |s| s.object.to_s }
      expect(objects).to include(MapLayers::Publication::GRID_METHOD,
                                 'http://publications.europa.eu/resource/authority/licence/CC_BY_4_0')
      expect(objects.grep(/The values come from/)).not_to be_empty
    end

    it 'passes on the error a WCS sends instead of a grid' do
      stub_request(:get, /\A#{Regexp.escape(wcs)}\?.*request=GetCoverage/)
        .to_return(body: '<?xml version="1.0"?><ows:ExceptionReport><ows:Exception><ows:ExceptionText>' \
                         'Requested subset out of range</ows:ExceptionText></ows:Exception></ows:ExceptionReport>')
      error, text = call('assign_units', { 'layer' => precipitation, 'points' => [madrid] })
      expect(error).to be(true)
      expect(text).to include('gis.miteco.gob.es answered with an error instead of a map: ' \
                              'Requested subset out of range')
    end

    it 'refuses points spread over too many cells, before fetching them' do
      stub_const('MapLayers::WcsCoverage::MAX_CELLS', 100)
      error, text = call('assign_units', { 'layer' => precipitation, 'points' => [madrid, guadalajara] })
      expect(error).to be(true)
      expect(text).to include('more than the 100 this server fetches at once')
      expect(a_request(:get, /request=GetCoverage/)).not_to have_been_made
    end

    it 'cannot be compared unit by unit' do
      wild = data('assign_units', { 'layer' => precipitation, 'points' => [madrid] })['files']['key']
      banked = data('assign_units', { 'layer' => precipitation, 'points' => [guadalajara] })['files']['key']
      error, text = call('unit_coverage', { 'occurrences_key' => wild, 'accessions_key' => banked })
      expect(error).to be(true)
      expect(text).to include('a value per point (a measurement), not units')
    end
  end

  describe 'a GeoTIFF read over HTTP' do
    let(:categories_url) { 'https://rasters.test/categories.tif' }
    let(:temperature_url) { 'https://rasters.test/scaled.tif' }

    it "places each point in its cell's category, reading only byte ranges" do
      serve_in_ranges(categories_url, File.join(fixtures, 'categories_lonlat.tif'))
      answer = data('assign_units', { 'layer' => categories, 'points' => [madrid, west, guadalajara] })
      expect(answer['points'].map { |p| p['units'] })
        .to eq([[{ 'unit' => '79', 'label' => '79' }], [{ 'unit' => '106', 'label' => '106' }], []])
      expect(answer['points'].first).not_to have_key('value')
      expect(answer['summary']).to include('points' => 3, 'placed' => 2, 'in_no_unit' => 1)
      expect(answer['source']['files']).to eq([categories_url])
      # identity: asked for gzip, a server may apply the range to the compressed stream (our LDP did).
      expect(a_request(:get, categories_url).with(headers: { 'Range' => /\Abytes=\d+-\d+\z/,
                                                             'Accept-Encoding' => 'identity' }))
        .to have_been_made.at_least_once
      expect(a_request(:get, categories_url).with { |r| r.headers['Accept-Encoding'] != 'identity' })
        .not_to have_been_made
      expect(csv_of(answer).lines.first).to eq("id,latitude,longitude,unit,label\n")
    end

    it 'downloads the whole file when the server refuses Range requests' do
      stub_request(:get, categories_url).to_return(body: File.binread(File.join(fixtures, 'categories_lonlat.tif')))
      answer = data('assign_units', { 'layer' => categories, 'points' => [madrid, west] })
      expect(answer['points'].map { |p| p['units'].map { |u| u['unit'] } }).to eq([['79'], ['106']])
    end

    it "applies the grid's scale and offset, and summarises the values" do
      serve_in_ranges(temperature_url, File.join(fixtures, 'scaled_lonlat.tif'))
      answer = data('assign_units', { 'layer' => temperature, 'points' => [madrid, west, guadalajara] })
      expect(answer['points'].map { |p| p['value'] }).to eq([-265.25, -262.55, nil])
      expect(answer['summary']).to include('with_value' => 2, 'without_value' => 1)
      expect(answer['summary']['values']).to eq('min' => -265.25, 'p25' => -265.25, 'median' => -262.55,
                                                'p75' => -262.55, 'max' => -262.55, 'mean' => -263.9)
    end

    it "says plainly when the publisher's server fails" do
      stub_request(:get, temperature_url).to_return(status: 503)
      error, text = call('assign_units', { 'layer' => temperature, 'points' => [madrid] })
      expect(error).to be(true)
      expect(text).to include('rasters.test', 'HTTP 503', 'a problem at the publisher')
    end
  end
end
