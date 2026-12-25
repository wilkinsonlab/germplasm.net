require 'tmpdir'
require 'rdf/trig'
require_relative '../spec_helper'
require_relative 'draft_index'

# map_layers and assign_units through the MCP handler, as an agent calls
# them. The FDP Index answers from the draft records; the publishers' files
# and the IEPNB WFS are stubbed with small fixtures.
RSpec.describe 'map layer tools' do
  fixtures = File.expand_path('../fixtures/map_layers', __dir__)
  provinces_json = File.read(File.join(fixtures, 'provinces.geojson'))
  gadm_json_url = 'https://geodata.ucdavis.edu/gadm/gadm4.1/json/gadm41_ESP_2.json'
  gadm_shp_url = 'https://geodata.ucdavis.edu/gadm/gadm4.1/shp/gadm41_ESP_shp.zip'
  series_p_url = 'https://www.miteco.gob.es/content/dam/miteco/es/biodiversidad/servicios/banco-datos-naturaleza/' \
                 'series_p_tcm30-199924.zip'
  wfs = %r{\Ahttps://iepnb\.gob\.es/geoserver/recursos_geneticos/wfs\?}
  ldp = { 'LDP_HOST' => 'http://ldp.test', 'LDP_USERNAME' => 'germplasm', 'LDP_PASSWORD' => 'secret',
          'LDP_FOLDER' => 'DAV/home/germplasm/layers' }

  let(:provinces) { "#{DraftIndex::BASE}gadm-esp-2" }
  let(:regions) { "#{DraftIndex::BASE}provenance-regions-es" }
  let(:madrid) { { 'id' => 'BGV-1', 'latitude' => 40.42, 'longitude' => -3.70 } }
  let(:guadalajara) { { 'id' => 'BGV-2', 'latitude' => 40.63, 'longitude' => -2.50 } }
  let(:at_sea) { { 'id' => 'BGV-3', 'latitude' => 38.0, 'longitude' => 2.0 } }

  around do |example|
    Dir.mktmpdir do |cache|
      with_env({ 'MAP_LAYERS_CACHE' => cache, 'LDP_HOST' => nil, 'LDP_USERNAME' => nil }) { example.run }
    end
  end

  before do
    MapLayers::Catalog.clear_cache
    DraftIndex.stub(self)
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

  describe 'map_layers' do
    it 'lists every registered layer, with what an agent needs to choose one' do
      answer = data('map_layers')
      # 8 for gap analysis (the two vegetation parts listed as their parent), 8 sources of elc_map's variables
      expect(answer['count']).to eq(16)
      provinces_entry = answer['layers'].find { |l| l['unit_kind'] == 'province' }
      expect(provinces_entry).to include('layer' => provinces, 'publisher' => 'GADM',
                                         'license' => 'https://gadm.org/license.html',
                                         'formats' => %w[shapefile geojson], 'usable' => true)
    end

    # Claude, on claude.ai (2026-12-25), listed Natura 2000 and vegetation series among the maps it could
    # use: map_layers gave no sign that their only sources (shapefiles, a WMS) could not be read. Shapefiles
    # can be read since 0.4.0, and precipitation (through MITECO's WCS) since 0.5.0, so every published
    # layer is usable now: a WMS-only test record keeps the not-usable path checked.
    it 'marks the layers assign_units cannot read yet, says why, and lists the usable ones first' do
      DraftIndex.stub(self, extra: [File.join(fixtures, 'wms_only.ttl')])
      answer = data('map_layers')
      usable = answer['layers'].map { |l| l['usable'] }
      expect(answer['usable']).to eq(usable.count(true))
      expect(usable).to eq(usable.sort_by { |u| u ? 0 : 1 })
      vegetation = answer['layers'].find { |l| l['title'] == 'Spain: potential vegetation series' }
      expect(vegetation).to include('usable' => true, 'formats' => ['shapefile'])
      picture = answer['layers'].find { |l| l['title'] == 'Test: a picture only' }
      expect(picture).to include('usable' => false, 'formats' => ['wms'])
      expect(picture['not_usable_because']).to include('cannot read wms maps yet')
      expect(answer['layers'].select { |l| l['usable'] }).to all(satisfy { |l| !l.key?('not_usable_because') })
    end

    it 'lists only the layers covering the points, narrowed by words' do
      answer = data('map_layers', { 'bounding_box' => [-16.5, 28.2, -16.3, 28.5], 'words' => 'vegetation' })
      expect(answer['layers'].map { |l| [l['title'], l['parts']&.size] })
        .to eq([['Spain: potential vegetation series', 2]])
    end

    it 'refuses a malformed bounding box' do
      expect(call('map_layers', { 'bounding_box' => [1, 2] }))
        .to eq([true, 'Error: bounding_box must be four numbers: [west, south, east, north].'])
    end
  end

  describe 'assign_units' do
    before do
      stub_request(:get, gadm_json_url).to_return(body: provinces_json)
      stub_request(:get, gadm_shp_url).to_return(body: File.binread(File.join(fixtures, 'gadm41_ESP_shp.zip')))
    end

    it "places each point in its province, from the publisher's shapefile" do
      answer = data('assign_units', { 'layer' => provinces, 'points' => [madrid, guadalajara, at_sea] })
      expect(answer['summary']).to eq(
        'points' => 3, 'placed' => 2, 'in_no_unit' => 1,
        'units' => [{ 'unit' => 'ESP.1.1_1', 'label' => 'Alpha', 'points' => 1 },
                    { 'unit' => 'ESP.1.2_1', 'label' => 'Beta', 'points' => 1 }]
      )
      expect(answer['points'].map { |p| [p['id'], p['units'].map { |u| u['label'] }] })
        .to eq([['BGV-1', ['Alpha']], ['BGV-2', ['Beta']], ['BGV-3', []]])
    end

    it 'names the source to acknowledge: the shapefile, its preferred distribution' do
      answer = data('assign_units', { 'layer' => provinces, 'points' => [madrid] })
      expect(answer['source']).to include('title' => 'Spain: provinces (GADM 4.1, level 2)', 'publisher' => 'GADM',
                                          'license' => 'https://gadm.org/license.html', 'files' => [gadm_shp_url])
      expect(answer['notes']).to eq([])
      expect(answer['files']).to be_nil # no LDP configured
    end

    it "falls back to the publisher's GeoJSON when the shapefile cannot be had, and says why" do
      stub_request(:get, gadm_shp_url).to_return(status: 503)
      answer = data('assign_units', { 'layer' => provinces, 'points' => [madrid] })
      expect(answer['source']['files']).to eq([gadm_json_url])
      expect(answer['points'].first['units']).to eq([{ 'unit' => 'ESP.1.1_1', 'label' => 'Alpha' }])
      expect(answer['notes'].first).to eq('Not used: The file server geodata.ucdavis.edu, run by GADM, is not ' \
                                          'responding (HTTP 503).')
    end

    it 'saves the CSV, the answer and a nanopub that acknowledges the map' do
      saved = {}
      stub_request(:put, %r{\Ahttp://ldp\.test/DAV/home/germplasm/layers/})
        .to_return do |req|
          saved[req.uri.path.split('.').last] = req.body
          { status: 201 }
        end
      answer = with_env(ldp) { data('assign_units', { 'layer' => provinces, 'points' => [madrid, at_sea] }) }

      key = answer['files']['key']
      expect(answer['files']['nanopub']).to eq("http://ldp.test/DAV/home/germplasm/layers/#{key}.trig")
      expect(saved['csv']).to eq("id,latitude,longitude,unit,label\nBGV-1,40.42,-3.7,ESP.1.1_1,Alpha\n" \
                                 "BGV-3,38.0,2.0,,\n")
      graph = RDF::Repository.new << RDF::TriG::Reader.new(saved['trig'])
      objects = graph.statements.map { |s| s.object.to_s }
      expect(objects).to include(gadm_shp_url, 'https://gadm.org/license.html', 'GADM',
                                 "#{DraftIndex::BASE}gadm-esp-2-shp")
    end

    it 'keeps its answer to the model bounded, and saves every point and unit' do
      stub_const('MapLayers::Tools::AssignUnits::POINTS_SHOWN', 1)
      stub_const('MapLayers::Tools::AssignUnits::UNITS_SHOWN', 1)
      saved = {}
      stub_request(:put, %r{\Ahttp://ldp\.test/DAV/home/germplasm/layers/})
        .to_return do |req|
          saved[req.uri.path.split('.').last] = req.body
          { status: 201 }
        end
      answer = with_env(ldp) { data('assign_units', { 'layer' => provinces, 'points' => [madrid, guadalajara] }) }

      expect(answer).not_to have_key('points')
      expect(answer['summary']).to include('units_total' => 2, 'units_not_shown' => 1)
      expect(answer['summary']['units'].size).to eq(1)
      full = JSON.parse(saved['json'])
      expect(full['summary']['units'].size).to eq(2)
      expect(full['points'].map { |p| p['id'] }).to eq(%w[BGV-1 BGV-2])
    end

    it 'reads a WFS, asking only for the area around the points (longitude first)' do
      regions_json = { type: 'FeatureCollection', features: [
        { type: 'Feature', properties: { nombre: 'Región 7' },
          geometry: { type: 'Polygon', coordinates: [[[-4, 40], [-2, 40], [-2, 41], [-4, 41], [-4, 40]]] } }
      ] }.to_json
      stub_request(:get, wfs).to_return(body: regions_json)
      answer = data('assign_units', { 'layer' => regions, 'points' => [madrid, guadalajara] })
      expect(answer['summary']['units']).to eq([{ 'unit' => 'Región 7', 'label' => 'Región 7', 'points' => 2 }])
      expect(a_request(:get, wfs).with(query: hash_including('version' => '1.0.0', 'srsName' => 'EPSG:4326',
                                                             'typeName' => 'recursos_geneticos:region_procedencia',
                                                             'bbox' => '-3.71,40.41,-2.49,40.64')))
        .to have_been_made
    end

    it 'puts back the coordinates of a WFS that answers latitude first, and says so' do
      stub_request(:get, wfs).to_return(body: File.read(File.join(fixtures, 'regions_lat_first.geojson')))
      answer = data('assign_units', { 'layer' => regions, 'points' => [madrid] })
      expect(answer['summary']['placed']).to eq(1)
      expect(answer['notes']).to include(/latitude first/)
    end

    it 'reports a source error when the only service is down (IEPNB on 2026-12-24)' do
      stub_request(:get, wfs).to_return(status: 503, body: 'no healthy upstream')
      error, text = call('assign_units', { 'layer' => regions, 'points' => [madrid] })
      expect(error).to be(true)
      expect(text).to include('No source of the layer', 'could be read', 'HTTP 503')
      expect(text).to include('The map service iepnb.gob.es, run by Ministerio para la Transición Ecológica y ' \
                              'el Reto Demográfico (MITECO), is not responding (HTTP 503).',
                              'This is a problem at the publisher, not in Germplasm.NET; try again later.')
      expect(a_request(:get, wfs)).to have_been_made.times(3)
    end

    it 'refuses an unknown layer and bad points, saying what would work' do
      expect(call('assign_units', { 'layer' => 'https://nowhere.example.org/x', 'points' => [madrid] }).last)
        .to include('Call map_layers')
      expect(call('assign_units', { 'layer' => provinces, 'points' => [{ 'latitude' => 95, 'longitude' => 0 }] }))
        .to eq([true, 'Error: Point 1 needs decimal latitude (-90..90) and longitude (-180..180).'])
    end
  end

  # A parent layer published in parts (spec/fixtures/map_layers/halves.ttl).
  describe 'assign_units on a layer published in parts' do
    let(:halves) { 'https://example.test/layers#halves' }
    let(:west) { { 'id' => 'W', 'latitude' => 40.5, 'longitude' => -3.5 } }
    let(:east) { { 'id' => 'E', 'latitude' => 40.5, 'longitude' => -2.5 } }

    # The citation query of the example notebook (section 17), unchanged.
    citation_query = <<~SPARQL
      PREFIX prov: <http://www.w3.org/ns/prov#>
      PREFIX dct:  <http://purl.org/dc/terms/>
      PREFIX rdfs: <http://www.w3.org/2000/01/rdf-schema#>
      PREFIX np:   <http://www.nanopub.org/nschema#>
      SELECT ?title ?file WHERE {
        GRAPH ?head { ?nanopub np:hasProvenance ?provenance }
        GRAPH ?provenance {
          ?activity prov:used ?copy .
          ?copy prov:hadPrimarySource ?file ; prov:generatedAtTime ?retrieved .
          ?copy prov:wasDerivedFrom ?distribution .
          ?distribution dct:isPartOf ?layer .
          OPTIONAL { ?layer dct:title ?title }
        }
      }
    SPARQL

    before do
      DraftIndex.stub(self, extra: [File.join(fixtures, 'halves.ttl')])
      stub_request(:get, 'https://example.test/west.geojson').to_return(body: provinces_json)
      stub_request(:get, 'https://example.test/east.geojson').to_return(body: provinces_json)
    end

    it 'reads every part that covers the points, and only those, and merges their units' do
      answer = data('assign_units', { 'layer' => halves, 'points' => [west, east] })
      expect(answer['points'].map { |p| [p['id'], p['units'].map { |u| u['label'] }] })
        .to eq([['W', ['Alpha']], ['E', ['Beta']]])
      expect(answer['source']['files']).to eq(%w[https://example.test/west.geojson https://example.test/east.geojson])
      expect(answer['source']['distribution']).to eq('Test: west half: GeoJSON (west); Test: east half: GeoJSON (east)')
      expect(a_request(:get, 'https://example.test/far.geojson')).not_to have_been_made
    end

    it 'says so when no part covers the points' do
      error, text = call('assign_units', { 'layer' => halves, 'points' => [at_sea] })
      expect([error, text]).to eq([true, 'Error: None of the parts of "Test: two halves" covers these points.'])
    end

    it "cites each part's own file in the nanopub, as the notebook reads it" do
      saved = {}
      stub_request(:put, %r{\Ahttp://ldp\.test/}).to_return do |req|
        saved[req.uri.path.split('.').last] = req.body
        { status: 201 }
      end
      with_env(ldp) { data('assign_units', { 'layer' => halves, 'points' => [west, east] }) }

      nanopub = RDF::Repository.new << RDF::TriG::Reader.new(saved['trig'])
      citations = SPARQL.execute(citation_query, nanopub).map { |row| [row[:title].to_s, row[:file].to_s] }
      expect(citations).to contain_exactly(['Test: west half', 'https://example.test/west.geojson'],
                                           ['Test: east half', 'https://example.test/east.geojson'])
      parts = nanopub.query([nil, RDF::URI('http://purl.org/dc/terms/isPartOf'), RDF::URI(halves)]).map { |st| st.subject.to_s }
      expect(parts).to contain_exactly('https://example.test/layers#west', 'https://example.test/layers#east')
    end
  end

  # MITECO's vegetation series: a parent layer whose Peninsula part is a zipped shapefile in ETRS89 / UTM
  # zone 30, with Windows-1252 names and no .cpg. The fixture is the test squares (make_fixtures.py).
  describe 'assign_units on a UTM shapefile' do
    before { stub_request(:get, series_p_url).to_return(body: File.binread(File.join(fixtures, 'series_p.zip'))) }

    it 'puts the points into the layer\'s coordinates and finds their units, holes and islands included' do
      points = [{ 'id' => 'holey', 'latitude' => 40.396585, 'longitude' => -3.683445 },
                { 'id' => 'hole', 'latitude' => 40.423814, 'longitude' => -3.648356 },
                { 'id' => 'island', 'latitude' => 40.389091, 'longitude' => -3.341686 },
                { 'id' => 'overlap', 'latitude' => 40.460104, 'longitude' => -3.601527 },
                { 'id' => 'none', 'latitude' => 40.424415, 'longitude' => -3.530478 }]
      answer = data('assign_units', { 'layer' => "#{DraftIndex::BASE}vegetation-series-es", 'points' => points })
      expect(answer['points'].to_h { |p| [p['id'], p['units'].map { |u| u['unit'] }] })
        .to eq('holey' => ['Peña-1'], 'hole' => [], 'island' => ['Islas-2'], 'overlap' => %w[Peña-1 Solapé-3],
               'none' => [])
      expect(answer['source']['files']).to eq([series_p_url])
    end
  end
end
