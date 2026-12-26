require 'chunky_png'
require 'rexml/document'
require 'tmpdir'
require_relative '../spec_helper'
require_relative '../map_layers/draft_index'
require_relative '../../maps/openapi'

# Map pages (/mcp/maps/<key>): views of saved results. The LDP is an
# in-memory store, as in gap_analysis_spec; the publishers' files are small
# fixtures.
RSpec.describe 'map pages' do
  fixtures = File.expand_path('../fixtures/map_layers', __dir__)
  gadm_json_url = 'https://geodata.ucdavis.edu/gadm/gadm4.1/json/gadm41_ESP_2.json'
  gadm_shp_url = 'https://geodata.ucdavis.edu/gadm/gadm4.1/shp/gadm41_ESP_shp.zip'
  ldp = { 'LDP_HOST' => 'http://ldp.test', 'LDP_USERNAME' => 'germplasm', 'LDP_PASSWORD' => 'secret',
          'LDP_FOLDER' => 'DAV/home/germplasm/maps', 'PUBLIC_URL' => 'https://mcp.test' }
  let(:folder) { 'http://ldp.test/DAV/home/germplasm/maps/' }
  let(:provinces) { "#{DraftIndex::BASE}gadm-esp-2" }
  let(:store) { {} }

  around do |example|
    Dir.mktmpdir do |cache|
      with_env(ldp.merge('MAP_LAYERS_CACHE' => cache)) { example.run }
    end
  end

  # GADM's provinces, with the region each belongs to (GID_1), as GADM's files have it.
  let(:gadm_provinces) do
    doc = JSON.parse(File.read(File.join(fixtures, 'provinces.geojson')))
    doc['features'].each { |f| f['properties'].merge!('GID_0' => 'ESP', 'GID_1' => 'ESP.1_1') }
    JSON.generate(doc)
  end

  before do
    MapLayers::Catalog.clear_cache
    Maps::DATA.clear
    Maps::IMAGES.clear
    DraftIndex.stub(self)
    stub_request(:get, gadm_json_url).to_return(body: gadm_provinces)
    stub_request(:get, gadm_shp_url).to_return(body: File.binread(File.join(fixtures, 'gadm41_ESP_shp.zip')))
    stub_request(:put, /\A#{Regexp.escape(folder)}/).to_return do |req|
      store["http://ldp.test#{req.uri.path}"] = req.body
      { status: 201 }
    end
    stub_request(:get, /\A#{Regexp.escape(folder)}/).to_return do |req|
      file = "http://ldp.test#{req.uri.path}"
      store.key?(file) ? { body: store[file] } : { status: 404 }
    end
  end

  def data(name, arguments = {})
    result = Mcp::Server.handle({ 'jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
                                  'params' => { 'name' => name, 'arguments' => arguments } })[:result]
    raise "tool error: #{result[:content].first[:text]}" if result[:isError]

    JSON.parse(result[:content].first[:text])
  end

  def saved(key, csv, answer)
    store["#{folder}#{key}.csv"] = csv
    store["#{folder}#{key}.json"] = JSON.generate(answer)
    key
  end

  # Alpha: three occurrences, Beta: one, one at sea; searched in GADM's ESP.1_1.
  let(:wild_key) do
    saved('00000000-0000-4000-8000-00000000000a',
          "id,latitude,longitude,basis_of_record,year,coordinate_uncertainty_m\n" \
          "1,40.5,-3.5,HUMAN_OBSERVATION,2020,30\n2,40.6,-3.6,HUMAN_OBSERVATION,2021,\n" \
          "3,40.7,-3.7,PRESERVED_SPECIMEN,1950,\n4,40.5,-2.5,HUMAN_OBSERVATION,2022,\n5,38.0,2.0,HUMAN_OBSERVATION,,\n",
          { 'species' => { 'gbif_name' => 'Papaver rhoeas L.' },
            'summary' => { 'gbif_records' => 5, 'points' => 5, 'capped' => false,
                           'areas' => [{ 'asked' => 'Somewhere', 'filter' => %w[gadmGid ESP.1_1] }] } })
  end

  let(:bank_key) do
    saved('00000000-0000-4000-8000-00000000000b',
          'bank,scientific_name,accession_number,latitude,longitude,decimal_latitude,decimal_longitude,' \
          "coordinate_format\n" \
          "https://bgv.bank.test/sl,Papaver rhoeas,BGV-1,4030--N,00330--W,40.5,-3.5,mcpd_dm\n",
          { 'species_name' => 'Papaver rhoeas', 'banks' => {} })
  end

  def placed(key)
    data('assign_units', { 'layer' => provinces, 'points_key' => key })['files']['key']
  end

  let(:coverage) do
    data('unit_coverage', { 'occurrences_key' => placed(wild_key), 'accessions_key' => placed(bank_key) })
  end

  def json_of(path)
    get path
    expect(last_response.status).to eq(200), last_response.body
    JSON.parse(last_response.body)
  end

  describe 'a gap analysis (unit_coverage)' do
    it "links its map page from the tool's answer, as files.map" do
      expect(coverage['files']['map']).to eq("https://mcp.test/mcp/maps/#{coverage['files']['key']}")
    end

    it 'gives the page every unit with its status, the gaps ranked with a real occurrence to label them' do
      page = json_of("/mcp/maps/#{coverage['files']['key']}/data.json")
      expect(page).to include('kind' => 'unit_coverage', 'title' => 'Gap analysis: Papaver rhoeas L.', 'raster' => nil)
      expect(page['units'].map { |u| u.slice('label', 'status', 'occurrences', 'accessions', 'gap') }).to eq(
        [{ 'label' => 'Alpha', 'status' => 'covered', 'occurrences' => 3, 'accessions' => 1 },
         { 'label' => 'Beta', 'status' => 'gap', 'occurrences' => 1, 'accessions' => 0, 'gap' => 1 }]
      )
      expect(page['units'].last['representative']).to eq('id' => '4', 'latitude' => 40.5, 'longitude' => -2.5)
    end

    it "carries each point's details: GBIF's record, the bank and its coordinates as written" do
      points = json_of("/mcp/maps/#{coverage['files']['key']}/data.json")['points']
      expect(points['occurrences'].size).to eq(5)
      expect(points['occurrences'].first).to include('id' => '1', 'lat' => 40.5, 'lon' => -3.5, 'year' => '2020',
                                                     'basis_of_record' => 'HUMAN_OBSERVATION',
                                                     'coordinate_uncertainty_m' => '30')
      expect(points['occurrences'].last['units']).to eq([]) # at sea
      expect(points['accessions']).to eq([{ 'id' => 'BGV-1', 'lat' => 40.5, 'lon' => -3.5, 'units' => ['ESP.1.1_1'],
                                            'bank' => 'bgv', 'bank_service' => 'https://bgv.bank.test/sl',
                                            'as_written' => '4030--N 00330--W', 'coordinate_format' => 'mcpd_dm' }])
    end

    it 'outlines where the occurrences were searched, from GADM, and acknowledges it' do
      area = json_of("/mcp/maps/#{coverage['files']['key']}/data.json")['study_area']
      expect(area['parts'].map { |p| p['name'] }).to eq(%w[Alpha Beta])
      expect(area['source']).to include('file' => gadm_json_url, 'license' => 'https://gadm.org/license.html')
      expect(area['parts'].first['rings'].first.first).to all(be_a(Float)) # [lat, lon]
    end

    it 'lists every file of every step, nanopubs included, and says outlines are not drawn yet' do
      page = json_of("/mcp/maps/#{coverage['files']['key']}/data.json")
      steps = page['files'].map { |f| f['step'] }.uniq
      expect(steps.first).to eq('Gap analysis (unit_coverage)')
      expect(steps).to include('Wild occurrences (occurrence_points, GBIF)',
                               'Bank accessions (species_location, FLAIR-GG banks)')
      expect(page['files'].map { |f| f['url'] }).to include("#{folder}#{wild_key}.trig", "#{folder}#{bank_key}.csv")
      expect(page['notes'].join).to include('The outlines of "Spain: provinces (GADM 4.1, level 2)" are not drawn yet')
    end

    it 'gives the gaps, the accessions and the occurrences in gaps as GPX and KML waypoints' do
      key = coverage['files']['key']
      get "/mcp/maps/#{key}/field.gpx"
      expect(last_response.headers['Content-Type']).to start_with('application/gpx+xml')
      names = REXML::Document.new(last_response.body).get_elements('//wpt/name').map(&:text)
      expect(names).to eq(['Gap 1', 'Accession BGV-1 (bgv)', 'Gap 1: GBIF 4'])
      get "/mcp/maps/#{key}/field.kml"
      folders = REXML::Document.new(last_response.body).get_elements('//Folder/name').map(&:text)
      expect(folders).to eq(['Gaps', 'Bank accessions', 'Wild occurrences'])
    end

    it 'serves the page with a strict content policy, and its own copy of Leaflet' do
      get "/mcp/maps/#{coverage['files']['key']}"
      expect(last_response.status).to eq(200)
      expect(last_response.headers['Content-Security-Policy']).to include("script-src 'self'", 'https://www.ign.es')
      expect(last_response.body).to include("map.js?v=#{Mcp::Server::VERSION}")
      get '/mcp/maps/assets/leaflet/leaflet.js'
      expect(last_response.headers['Content-Type']).to start_with('text/javascript')
      expect(last_response.body).to start_with('/* @preserve')
      get '/mcp/maps/assets/../app.rb'
      expect(last_response.status).to eq(404)
    end
  end

  describe 'an assign_units result' do
    it 'draws the points in their units, and outlines the search area for occurrences' do
      page = json_of("/mcp/maps/#{placed(wild_key)}/data.json")
      expect(page['kind']).to eq('assign_units')
      expect(page['units'].map { |u| [u['label'], u['occurrences']] }).to eq([['Alpha', 3], ['Beta', 1]])
      expect(page['study_area']).not_to be_nil
    end
  end

  describe 'an ELC map' do
    let(:elc_key) { '00000000-0000-4000-8000-0000000000e1' }

    # 4 columns x 3 rows of 1 degree, from 44N 4W; category 0 is no data.
    before do
      Dir.mktmpdir do |dir|
        cells = [1, 1, 2, 0, 1, 3, 2, 2, 3, 3, 3, nil]
        path = Geotiff.write(File.join(dir, 'm.tif'), cells, width: 4, height: 3, origin: [-4.0, 44.0],
                                                             cell_size: [1.0, 1.0], epsg: 4326, type: :uint8, nodata: 0)
        store["#{folder}#{elc_key}.tif"] = File.binread(path)
      end
      elevation = { 'name' => 'elevation', 'label' => 'Elevation', 'unit' => 'm' }
      legend = (1..3).map do |c|
        { 'category' => c, 'code' => "#{c}11", 'climate' => c, 'terrain' => 1, 'soil' => 1, 'cells' => 3,
          'variables' => { 'elevation' => { 'mean' => 100.0 * c, 'min' => 1, 'max' => 900 } } }
      end
      store["#{folder}#{elc_key}.json"] = JSON.generate(
        'kind' => 'elc_map', 'legend' => legend,
        'summary' => { 'area' => { 'title' => 'Testland' },
                       'grid' => { 'bbox' => [-4.0, 41.0, 0.0, 44.0], 'width' => 4, 'height' => 3,
                                   'cell_degrees' => 1.0 },
                       'components' => { 'terrain' => { 'variables' => [elevation] } } }
      )
      store["#{folder}#{elc_key}.csv"] = "category,code\n1,111\n"
    end

    it "describes every category (label, each variable's mean and range) for clicks on any cell" do
      page = json_of("/mcp/maps/#{elc_key}/data.json")
      expect(page).to include('kind' => 'elc_map', 'title' => 'ELC map of Testland')
      expect(page['raster']).to include('bounds' => [[41.0, -4.0], [44.0, 0.0]], 'cells' => [0, 3, 0, 2])
      expect(page['raster']['categories']['2']).to eq(
        'label' => 'climate 2, terrain 1, soil 1',
        'values' => { 'elevation' => { 'mean' => 200.0, 'min' => 1, 'max' => 900 } }
      )
      expect(page['raster']['variables']).to eq('elevation' => { 'label' => 'Elevation', 'unit' => 'm' })
    end

    it 'draws the categories as a PNG in Web Mercator rows, each pixel carrying its category' do
      page = json_of("/mcp/maps/#{elc_key}/data.json")
      get "/mcp/maps/#{elc_key}/units.png"
      expect(last_response.headers['Content-Type']).to eq('image/png')
      png = ChunkyPNG::Image.from_blob(last_response.body)
      expect([png.width, png.height]).to eq([page['raster']['width'], page['raster']['height']])
      category = ->(x, y) { ChunkyPNG::Color.a(png[x, y]).zero? ? 0 : (ChunkyPNG::Color.r(png[x, y]) * 256) + ChunkyPNG::Color.g(png[x, y]) }
      scale = png.width / 4
      expect((0...4).map { |c| category.call((c * scale) + 1, 0) }).to eq([1, 1, 2, 0]) # top row; 0 is transparent
      expect((0...4).map { |c| category.call((c * scale) + 1, png.height - 1) }).to eq([3, 3, 3, 0])
      # Down the third column: 2, 2, 3 in the grid; the grid's top row is the taller on the map (Mercator).
      column = (0...png.height).map { |y| category.call((2 * scale) + 1, y) }
      expect(column.chunk_while { |a, b| a == b }.map(&:first)).to eq([2, 3])
      expect(column.count(2)).to be > 2 * column.count(3) * 0.9
    end
  end

  describe 'the lookup (GET /mcp/maps?key=..., for the Virtual Platform)' do
    it "answers with the map page's address and what the result is, as JSON" do
      key = coverage['files']['key']
      answer = json_of("/mcp/maps?key=#{key.upcase}")
      page = "https://mcp.test/mcp/maps/#{key}"
      expect(answer).to eq('key' => key, 'map_page' => page, 'title' => 'Gap analysis: Papaver rhoeas L.',
                           'kind' => 'unit_coverage', 'map' => coverage.dig('layer', 'title'),
                           'data' => "#{page}/data.json",
                           'field_waypoints' => { 'gpx' => "#{page}/field.gpx", 'kml' => "#{page}/field.kml" })
      expect(last_response.headers['Content-Type']).to start_with('application/json')
      expect(json_of("/mcp/maps/?key=#{key}")['map_page']).to eq(page)
    end

    it 'says what is wrong as {"error": ...}: no key, a key that cannot be drawn, the store down' do
      get '/mcp/maps'
      expect(last_response.status).to eq(400)
      expect(JSON.parse(last_response.body)['error']).to start_with('Give key')
      get '/mcp/maps?key=not-a-key'
      expect(last_response.status).to eq(400)
      get "/mcp/maps?key=#{wild_key}"
      expect(last_response.status).to eq(404)
      expect(JSON.parse(last_response.body)['error']).to start_with('only the results of')
      stub_request(:get, /\A#{Regexp.escape(folder)}/).to_return(status: 503)
      get '/mcp/maps?key=00000000-0000-4000-8000-0000000000ff'
      expect(last_response.status).to eq(503)
      expect(JSON.parse(last_response.body)).to have_key('error')
    end

    it 'is described by an OpenAPI document whose path and server make the address in its DCAT record' do
      doc = Maps::Openapi.document(public_url: 'https://vp.linkeddata.systems/', server_version: '9.9.9')
      expect(doc['servers'].first['url'] + doc['paths'].keys.first).to eq('https://vp.linkeddata.systems/mcp/maps')
      key = doc.dig('paths', '/mcp/maps', 'get', 'parameters').first
      expect(key).to include('name' => 'key', 'in' => 'query', 'required' => true)
    end
  end

  describe 'keys that cannot be drawn' do
    it 'says why, as plain text' do
      get "/mcp/maps/#{wild_key}/data.json"
      expect(last_response.status).to eq(404)
      expect(last_response.body).to eq('only the results of unit_coverage, assign_units and elc_map can be drawn')
      get '/mcp/maps/00000000-0000-4000-8000-0000000000ff/data.json'
      expect(last_response.status).to eq(404)
      expect(last_response.body).to start_with('Nothing is saved under the key')
    end

    it 'says when the store of saved results does not answer' do
      stub_request(:get, /\A#{Regexp.escape(folder)}/).to_return(status: 503)
      get "/mcp/maps/#{wild_key}/data.json"
      expect(last_response.status).to eq(503)
    end
  end
end

RSpec.describe Maps::Window do
  let(:grid) do
    described_class::Grid.new(west: -10.0, south: 30.0, east: 0.0, north: 40.0, cell: 1.0, width: 10, height: 10)
  end

  it 'takes the points with a margin, within the grid' do
    window = described_class.around(grid, [[-5.0, 35.0], [-4.0, 36.0]])
    # The box -5..-4, 35..36N, widened by 0.25 degrees: cells 4-6 across, rows 3-5 down.
    expect([window.first_col, window.last_col, window.first_row, window.last_row]).to eq([4, 6, 3, 5])
    expect(window.leaflet_bounds).to eq([[34.0, -6.0], [37.0, -3.0]])
    expect(described_class.around(grid, [[-50.0, 0.0], [50.0, 80.0]]).columns).to eq(10)
  end

  it 'makes Mercator rows: more picture rows for a degree further north' do
    tall = described_class::Grid.new(west: 0.0, south: 0.0, east: 10.0, north: 60.0, cell: 10.0, width: 1, height: 6)
    window = described_class.new(tall, 0, 0, 0, 5)
    rows = window.source_rows
    expect([rows.first, rows.last]).to eq([0, 5])
    expect(rows).to eq(rows.sort)
    expect(rows.count(0)).to be > 1.5 * rows.count(5) # 50-60N is about twice as tall on the map as 0-10N
    expect(window.image_height).to be > 6 * window.image_width # and the whole more than 60/10
  end
end

RSpec.describe Maps::StudyArea do
  it 'simplifies outlines (Douglas-Peucker): straight runs shrink, corners stay' do
    points = [[0, 0], [1, 0.0001], [2, 0], [2, 1], [2, 2], [0, 2], [0, 0]]
    expect(described_class.douglas_peucker(points, 0.01)).to eq([[0, 0], [2, 0], [2, 2], [0, 2], [0, 0]])
  end

  it 'reads the GADM ids occurrence_points searched, and their levels' do
    answer = { 'summary' => { 'areas' => [{ 'filter' => %w[gadmGid ESP.8_1] }, { 'filter' => %w[country ES] }] } }
    expect(described_class.gadm_ids(answer)).to eq(['ESP.8_1'])
    expect(%w[ESP ESP.8_1 ESP.8.1_1].map { |g| described_class.level_of(g) }).to eq([0, 1, 2])
  end
end
