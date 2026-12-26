require 'tmpdir'
require 'rdf/trig'
require_relative '../spec_helper'

# elc_map end to end, with stand-in publishers: an area of two squares
# (GeoJSON), and three GeoTIFFs written here and served in byte ranges, as
# CHELSA serves its files. Terrain is latitude and longitude, so no WCS.
# The map then goes into assign_units by its key. The LDP is an in-memory
# store.
RSpec.describe 'elc_map' do
  ldp = { 'LDP_HOST' => 'http://ldp.test', 'LDP_USERNAME' => 'germplasm', 'LDP_PASSWORD' => 'secret',
          'LDP_FOLDER' => 'DAV/home/germplasm/elc' }
  let(:tiff) { 'https://www.iana.org/assignments/media-types/image/tiff' }
  let(:folder) { 'http://ldp.test/DAV/home/germplasm/elc/' }
  let(:store) { {} }

  let(:base) { 'https://example.test/layers#' }
  let(:squares_url) { 'https://example.test/squares.geojson' }
  # West: lon 0-1, East: lon 1-2; lat 40-41.
  let(:squares) do
    square = lambda do |name, x|
      { type: 'Feature', properties: { name: name },
        geometry: { type: 'Polygon', coordinates: [[[x, 40], [x + 1, 40], [x + 1, 41], [x, 41], [x, 40]]] } }
    end
    JSON.generate(type: 'FeatureCollection', features: [square.call('West', 0), square.call('East', 1)])
  end

  let(:area) do
    MapLayers::Layer.new(iri: "#{base}squares", title: 'Two squares', unit_kind: 'square', themes: [],
                         publisher_name: 'Square Maps', license: 'https://creativecommons.org/licenses/by/4.0/',
                         parts: [], alternatives: [],
                         distributions: [MapLayers::Distribution.new(
                           iri: "#{base}squares-geojson", title: 'GeoJSON', download_url: squares_url,
                           media_type: 'https://www.iana.org/assignments/media-types/application/geo+json',
                           unit_attribute: 'name', label_attribute: 'name', packaged_files: [], filter_values: []
                         )])
  end

  # A measurement layer served from a GeoTIFF of 0.05-degree cells over
  # lon -0.5 to 2.5, lat 39.5 to 41.5, with the value +value+ gives.
  def raster_layer(name, &value)
    path = File.join(@dir, "#{name}.tif")
    cells = (0...40).flat_map do |row|
      (0...60).map { |col| value.call(-0.5 + ((col + 0.5) * 0.05), 41.5 - ((row + 0.5) * 0.05)) }
    end
    Geotiff.write(path, cells, width: 60, height: 40, origin: [-0.5, 41.5], cell_size: [0.05, 0.05], epsg: 4326,
                               type: :float32, nodata: -9999)
    url = "https://example.test/#{name}.tif"
    serve_in_ranges(url, path)
    MapLayers::Layer.new(iri: "#{base}#{name}", title: name.capitalize, unit_kind: name, themes: [],
                         publisher_name: 'Raster Maps', license: 'https://creativecommons.org/publicdomain/zero/1.0/',
                         cell_value: :measurement, parts: [], alternatives: [],
                         distributions: [MapLayers::Distribution.new(iri: "#{base}#{name}-tif", title: 'GeoTIFF',
                                                                     download_url: url, media_type: tiff,
                                                                     packaged_files: [], filter_values: [])])
  end

  def serve_in_ranges(url, file)
    body = File.binread(file)
    stub_request(:get, url).to_return do |req|
      from, to = req.headers['Range'].to_s[/bytes=(\d+-\d+)/, 1].split('-').map(&:to_i)
      { status: 206, body: body.byteslice(from..to),
        headers: { 'Content-Range' => "bytes #{from}-#{[to, body.bytesize - 1].min}/#{body.bytesize}" } }
    end
  end

  # Climate: warm in the East, wetter to the north; soil: sandy in the West.
  let(:layers) do
    [area,
     raster_layer('temperature') { |lon, _| lon < 1 ? 10.0 : 16.0 },
     raster_layer('rain') { |_, lat| lat < 40.5 ? 400.0 : 700.0 },
     raster_layer('sand') { |lon, lat| lon < 1 && lat > 40.3 ? 800.0 : 200.0 }].to_h { |l| [l.iri, l] }
  end

  let(:arguments) do
    { 'area_layer' => "#{base}squares", 'climate' => ["#{base}temperature", "#{base}rain"],
      'terrain' => %w[latitude longitude], 'soil' => ["#{base}sand"], 'resolution_arcsec' => 600, 'max_clusters' => 4 }
  end

  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      Dir.mktmpdir { |cache| with_env(ldp.merge('MAP_LAYERS_CACHE' => cache)) { example.run } }
    end
  end

  before do
    Elc::Jobs.clear
    known = layers # built here, not lazily in the job's thread
    allow(MapLayers::Catalog).to receive(:find) { |iri| known[iri] }
    stub_request(:get, squares_url).to_return(body: squares)
    stub_request(:put, /\A#{Regexp.escape(folder)}/).to_return do |req|
      store["http://ldp.test#{req.uri.path}"] = req.body
      { status: 201 }
    end
    stub_request(:get, /\A#{Regexp.escape(folder)}/).to_return do |req|
      file = "http://ldp.test#{req.uri.path}"
      store.key?(file) ? { body: store[file] } : { status: 404 }
    end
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

  it 'makes the map, saves it with its legend and provenance, and answers within the bounds' do
    answer = data('elc_map', arguments)
    expect(answer['status']).to eq('done')
    summary = answer['summary']
    expect(summary['area']).to include('title' => 'Two squares', 'units' => %w[West East], 'cells' => 72)
    # Lined up with CHELSA's grid, whose edges are 0.5" off whole degrees: one more cell each way.
    expect(summary['grid']).to include('resolution_arcsec' => 600, 'width' => 13, 'height' => 7)
    expect(summary['components'].keys).to eq(%w[climate terrain soil])
    expect(summary['components']['climate']['variables'].map { |v| v['name'] })
      .to eq(["#{base}temperature", "#{base}rain"])
    expect(summary['categories']).to eq(answer['legend_total'])
    expect(summary['cells_with_category']).to eq(72)
    expect(answer['legend'].sum { |row| row['cells'] }).to eq(72)
    expect(answer['legend'].first['means'].keys).to include("#{base}temperature", 'latitude', "#{base}sand")
    expect(answer).not_to have_key('clusters') # left to the saved answer
    expect(answer['sources'].map { |s| s['role'] }).to eq(%w[area variable variable variable])
    expect(answer['sources'].first).to include('publisher' => 'Square Maps', 'files' => [squares_url])

    files = answer['files']
    expect(files.keys).to include('key', 'legend_csv', 'answer_json', 'map_geotiff', 'nanopub')
    expect(files['map_geotiff']).to eq("#{folder}#{files['key']}.tif")
    saved = JSON.parse(store[files['answer_json']])
    expect(saved).to include('kind' => 'elc_map', 'clusters' => be_a(Hash))
    expect(saved['legend'].first['variables']["#{base}temperature"].keys).to eq(%w[mean min max])
    expect(CSV.parse(store[files['legend_csv']], headers: true).size).to eq(answer['legend_total'])

    nanopub = RDF::Repository.new.tap { |r| r << RDF::TriG::Reader.new(store[files['nanopub']]) }
    used = nanopub.query({ predicate: RDF::URI('http://www.w3.org/ns/prov#used') }).map { |s| s.object.to_s }
    expect(used).to include("#{base}squares", "#{base}sand", 'https://example.test/rain.tif', squares_url)
  end

  it 'saves a GeoTIFF of category numbers, 0 outside the area, that the geotiff gem reads back' do
    answer = data('elc_map', arguments)
    path = File.join(@dir, 'map.tif')
    File.binwrite(path, store[answer['files']['map_geotiff']])
    raster = Geotiff.open(path)
    expect([raster.width, raster.height, raster.epsg]).to eq([13, 7, 4326])
    expect(raster.values([[1.0, 39.9]])).to eq([nil]) # outside the area: no data (0)
    inside = raster.values([[0.5, 40.5], [1.5, 40.5]])
    expect(inside).to all(be_between(1, answer['legend_total']))
    expect(inside.uniq.size).to eq(2) # the East is warmer: another climate cluster
  ensure
    raster&.close
  end

  it "gives the map to assign_units by its key: each point's unit is its category, labelled by its clusters" do
    key = data('elc_map', arguments)['files']['key']
    placed = data('assign_units', 'layer' => key,
                                  'points' => [{ 'id' => 'W', 'latitude' => 40.7, 'longitude' => 0.5 },
                                               { 'id' => 'E', 'latitude' => 40.7, 'longitude' => 1.5 },
                                               { 'id' => 'sea', 'latitude' => 38.0, 'longitude' => 5.0 }])
    expect(placed['summary']).to include('points' => 3, 'placed' => 2, 'in_no_unit' => 1)
    labels = placed['summary']['units'].map { |u| u['label'] }
    expect(labels).to all(match(/\Aclimate \d, terrain \d, soil \d\z/))
    expect(placed['source']).to include('unit_kind' => 'ELC category', 'layer' => "#{folder}#{key}.json")
  end

  it 'refuses a key that holds something other than an ELC map' do
    key = '00000000-0000-4000-8000-000000000009'
    store["#{folder}#{key}.json"] = JSON.generate('summary' => {})
    error, text = call('assign_units', 'layer' => key, 'points' => [{ 'latitude' => 40.5, 'longitude' => 0.5 }])
    expect(error).to be(true)
    expect(text).to include("The key #{key} is not an ELC map")
  end

  it 'says the map is still being made, and does not keep that as the snapshot' do
    allow(Elc::Jobs).to receive(:run).and_return([:running, Time.utc(2026, 12, 25, 10)],
                                                 [:busy, Time.utc(2026, 12, 25, 10)])
    first = data('elc_map', arguments)
    expect(first).to include('status' => 'running', 'started' => '2026-12-25T10:00:00Z')
    expect(first['message']).to include('exactly the same arguments')
    expect(first).not_to have_key('files')
    expect(data('elc_map', arguments)['status']).to eq('busy') # asked again: not reused
  end

  # The FDP Index checks a data service with a plain GET of its address (2026-12-26).
  it 'makes no map for a GET with no query string (a liveness check), but does with any parameter' do
    allow(Elc::Jobs).to receive(:run).and_return([:running, Time.utc(2026, 12, 25, 10)])
    get '/mcp/tools/elc_map'
    expect(last_response.status).to eq(200)
    expect(JSON.parse(last_response.body)).to include('status' => 'no_parameters')
    expect(JSON.parse(last_response.body)['message']).to include('?area_layer=', 'POST {}')
    expect(Elc::Jobs).not_to have_received(:run)
    get '/mcp/tools/elc_map?area_layer='
    expect(JSON.parse(last_response.body)['status']).to eq('running')
    expect(Elc::Jobs).to have_received(:run).with(Mcp::SnapshotCache.key_for('elc_map', {}))
  end

  it 'reuses the finished map for the same call' do
    first = data('elc_map', arguments)
    again = data('elc_map', arguments.to_a.reverse.to_h)
    expect(again['files']['key']).to eq(first['files']['key'])
    expect(again['snapshot']['reused']).to be(true)
  end

  it 'says which units exist when a name is not one of them, and checks the numbers' do
    error, text = call('elc_map', arguments.merge('include_units' => ['North']))
    expect(error).to be(true)
    expect(text).to include('North: not a unit of this layer. Its units are: East; West')
    error, text = call('elc_map', arguments.merge('resolution_arcsec' => 45))
    expect([error, text]).to eq([true, 'Error: resolution must be one of 30, 150, 300, 600 arc-seconds'])
    error, text = call('elc_map', arguments.merge('max_clusters' => 'many'))
    expect(error).to be(true)
    expect(text).to include('"many" is not a whole number')
  end
end
