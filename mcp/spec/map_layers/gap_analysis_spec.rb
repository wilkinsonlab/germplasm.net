require 'tmpdir'
require 'rdf/trig'
require_relative '../spec_helper'
require_relative 'draft_index'

# Slice 2: tools pass points to each other by key, on the server. The LDP is
# an in-memory store (PUT keeps a file, GET returns it); the FDP Index answers
# from the published records; the publishers' files are small fixtures.
RSpec.describe 'gap analysis by keys' do
  fixtures = File.expand_path('../fixtures/map_layers', __dir__)
  gadm_json_url = 'https://geodata.ucdavis.edu/gadm/gadm4.1/json/gadm41_ESP_2.json'
  gadm_shp_url = 'https://geodata.ucdavis.edu/gadm/gadm4.1/shp/gadm41_ESP_shp.zip'
  geoboundaries_url = 'https://www.geoboundaries.org/data/snapshots/1c423398df24ddf6e730b116567d2181c9782778d0459c3f3b76ca2f9f12b6bc/gbOpen/ESP/ADM2/geoBoundaries-ESP-ADM2.geojson'
  ldp = { 'LDP_HOST' => 'http://ldp.test', 'LDP_USERNAME' => 'germplasm', 'LDP_PASSWORD' => 'secret',
          'LDP_FOLDER' => 'DAV/home/germplasm/gap' }
  let(:folder) { 'http://ldp.test/DAV/home/germplasm/gap/' }

  let(:provinces) { "#{DraftIndex::BASE}gadm-esp-2" }
  let(:regions) { "#{DraftIndex::BASE}provenance-regions-es" }
  let(:store) { {} }

  around do |example|
    Dir.mktmpdir do |cache|
      with_env(ldp.merge('MAP_LAYERS_CACHE' => cache)) { example.run }
    end
  end

  before do
    MapLayers::Catalog.clear_cache
    DraftIndex.stub(self)
    stub_request(:get, gadm_json_url).to_return(body: File.read(File.join(fixtures, 'provinces.geojson')))
    stub_request(:get, gadm_shp_url).to_return(body: File.binread(File.join(fixtures, 'gadm41_ESP_shp.zip')))
    stub_request(:put, /\A#{Regexp.escape(folder)}/).to_return do |req|
      store["http://ldp.test#{req.uri.path}"] = req.body # WebMock's URIs carry the port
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

  # A saved set of points, as another tool leaves it.
  def saved(key, csv, answer = {})
    store["#{folder}#{key}.csv"] = csv
    store["#{folder}#{key}.json"] = JSON.generate(answer)
    key
  end

  let(:wild_key) do
    # Alpha: three occurrences (one listed twice), Beta: one, and one at sea.
    saved('00000000-0000-4000-8000-00000000000a',
          "id,latitude,longitude,basis_of_record\n1,40.5,-3.5,HUMAN_OBSERVATION\n2,40.6,-3.6,HUMAN_OBSERVATION\n" \
          "3,40.7,-3.7,PRESERVED_SPECIMEN\n3,40.7,-3.7,PRESERVED_SPECIMEN\n4,40.5,-2.5,HUMAN_OBSERVATION\n" \
          "5,38.0,2.0,HUMAN_OBSERVATION\n",
          { 'summary' => { 'gbif_records' => 9, 'points' => 5, 'capped' => true } })
  end

  let(:bank_key) do
    # species_location's CSV: raw coordinates as the bank wrote them, and the decimals.
    saved('00000000-0000-4000-8000-00000000000b',
          "bank,scientific_name,accession_number,latitude,longitude,decimal_latitude,decimal_longitude\n" \
          "https://bank.test/sl,Papaver rhoeas,BGV-1,4030--N,00330--W,40.5,-3.5\n" \
          "https://bank.test/sl,Papaver rhoeas,BGV-2,,,,\n" \
          "https://bank.test/sl,Papaver rhoeas,BGV-3,4300--N,00800--W,43.0,-8.0\n",
          { 'species_name' => 'Papaver rhoeas', 'banks' => {} })
  end

  describe 'assign_units with points_key' do
    it 'reads the saved points (decimal coordinates first), leaves out rows without them, and says so' do
      answer = data('assign_units', { 'layer' => provinces, 'points_key' => bank_key })
      expect(answer['summary']).to include('points' => 2, 'placed' => 1, 'in_no_unit' => 1)
      expect(answer['points'].map { |p| p['id'] }).to eq(%w[BGV-1 BGV-3])
      expect(answer['notes']).to include('1 rows of the saved set had no usable coordinates and were left out.')
      expect(answer['source']['points']).to eq('key' => bank_key, 'csv' => "#{folder}#{bank_key}.csv",
                                               'made_by' => 'species_location')
    end

    it 'cites the saved points in its nanopub, as used and as a source' do
      answer = data('assign_units', { 'layer' => provinces, 'points_key' => wild_key })
      graph = RDF::Repository.new << RDF::TriG::Reader.new(store[answer['files']['nanopub']])
      used = graph.statements.select { |s| s.predicate.to_s.end_with?('prov#used') }.map { |s| s.object.to_s }
      derived = graph.statements.select { |s| s.predicate.to_s.end_with?('prov#wasDerivedFrom') }
                     .map { |s| s.object.to_s }
      expect(used).to include("#{folder}#{wild_key}.csv")
      expect(derived).to include("#{folder}#{wild_key}.csv")
    end

    it 'wants points_key or points, not both and not neither, and a real key' do
      both = { 'layer' => provinces, 'points_key' => wild_key, 'points' => [{ 'latitude' => 40, 'longitude' => -3 }] }
      expect(call('assign_units', both)).to eq([true, 'Error: Give points_key or points, not both.'])
      expect(call('assign_units', { 'layer' => provinces }))
        .to eq([true, 'Error: Give points_key (a saved set of points) or points.'])
      expect(call('assign_units', { 'layer' => provinces, 'points_key' => 'Papaver rhoeas' }).last)
        .to start_with('Error: points_key must be a key as a tool gave it')
      expect(call('assign_units', { 'layer' => provinces, 'points_key' => '00000000-0000-4000-8000-0000000000ff' }))
        .to eq([true, 'Error: Nothing is saved under the key 00000000-0000-4000-8000-0000000000ff (points_key). ' \
                      'Use a key exactly as a tool returned it.'])
    end

    it 'says so when the store of saved results does not answer' do
      stub_request(:get, /\A#{Regexp.escape(folder)}/).to_return(status: 503)
      error, text = call('assign_units', { 'layer' => provinces, 'points_key' => wild_key })
      expect(error).to be(true)
      expect(text).to start_with('Error: The store of saved results (ldp.test) did not answer')
    end

    it 'says keys cannot be used where the server keeps no files' do
      with_env('LDP_HOST' => nil) do
        expect(call('assign_units', { 'layer' => provinces, 'points_key' => wild_key }))
          .to eq([true, 'Error: This server keeps no files, so keys cannot be used here.'])
      end
    end
  end

  describe 'an alternative layer, when none of the sources can be read' do
    before do
      stub_request(:get, gadm_json_url).to_return(status: 503)
      stub_request(:get, gadm_shp_url).to_return(status: 503)
      stub_request(:get, geoboundaries_url)
        .to_return(body: File.read(File.join(fixtures, 'provinces_geoboundaries.geojson')))
    end

    it "uses geoBoundaries' provinces instead of GADM's, and says so and why" do
      answer = data('assign_units', { 'layer' => provinces, 'points_key' => wild_key })
      expect(answer['source']).to include('layer' => "#{DraftIndex::BASE}geoboundaries-esp-adm2",
                                          'layer_requested' => provinces,
                                          'title' => 'Spain: provinces (geoBoundaries, from INE)',
                                          'files' => [geoboundaries_url])
      expect(answer['summary']['units'].map { |u| u['label'] }).to eq(['Alpha (gB)', 'Beta (gB)'])
      expect(answer['notes'].first).to include(
        'The file server geodata.ucdavis.edu, run by GADM, is not responding (HTTP 503)',
        'So the alternative layer "Spain: provinces (geoBoundaries, from INE)" (geoBoundaries (William & Mary ' \
        'geoLab)) was used instead'
      )
      expect(answer['notes'].first.scan('geodata.ucdavis.edu').size).to eq(1) # the same reason twice, said once
    end

    it 'gives every reason when the alternative cannot be read either' do
      stub_request(:get, geoboundaries_url).to_return(status: 503)
      error, text = call('assign_units', { 'layer' => provinces, 'points_key' => wild_key })
      expect(error).to be(true)
      expect(text).to include('geodata.ucdavis.edu', 'www.geoboundaries.org')
    end
  end

  describe 'unit_coverage' do
    def placed(key, layer = provinces)
      data('assign_units', { 'layer' => layer, 'points_key' => key })['files']['key']
    end

    it 'counts covered units and gaps on every point, as the notebook defines coverage' do
      answer = data('unit_coverage', { 'occurrences_key' => placed(wild_key), 'accessions_key' => placed(bank_key) })
      expect(answer['summary']).to eq(
        'occurrence_units' => 2, 'covered_units' => 1, 'coverage_percent' => 50.0, 'gap_units' => 1,
        'occurrence_points' => 4, 'occurrence_points_in_covered_units' => 3,
        'occurrence_points_in_covered_units_percent' => 75.0, 'occurrence_points_in_no_unit' => 1,
        'accession_points' => 1, 'accession_units' => 1, 'banked_only_units' => 0, 'accession_points_in_no_unit' => 1
      )
      expect(answer['gaps']).to eq([{ 'unit' => 'ESP.1.2_1', 'label' => 'Beta', 'occurrence_points' => 1,
                                      'centre' => { 'latitude' => 40.5, 'longitude' => -2.5 } }])
      expect(answer['covered']).to eq([{ 'unit' => 'ESP.1.1_1', 'label' => 'Alpha', 'occurrence_points' => 3,
                                         'accession_points' => 1 }])
      expect(answer['layer']).to include('title' => 'Spain: provinces (GADM 4.1, level 2)', 'publisher' => 'GADM')
    end

    it "passes on that GBIF's points were capped" do
      answer = data('unit_coverage', { 'occurrences_key' => placed(wild_key), 'accessions_key' => placed(bank_key) })
      expect(answer['notes']).to include('The wild occurrences were capped: GBIF holds 9, 5 were used. Units with ' \
                                         'only uncounted records may be missing.')
    end

    it 'saves every unit, and a nanopub deriving from both inputs and their nanopubs' do
      wild = placed(wild_key)
      bank = placed(bank_key)
      answer = data('unit_coverage', { 'occurrences_key' => wild, 'accessions_key' => bank })
      expect(store[answer['files']['units_csv']]).to eq(
        "unit,label,occurrence_points,accession_points,status\nESP.1.1_1,Alpha,3,1,covered\nESP.1.2_1,Beta,1,0,gap\n"
      )
      graph = RDF::Repository.new << RDF::TriG::Reader.new(store[answer['files']['nanopub']])
      derived = graph.statements.select { |s| s.predicate.to_s.end_with?('prov#wasDerivedFrom') }
                     .map { |s| s.object.to_s }
      expect(derived).to include("#{folder}#{wild}.csv", "#{folder}#{bank}.csv", "#{folder}#{wild}.trig",
                                 "#{folder}#{bank}.trig")
    end

    it 'lists at most LISTED of each kind, and says how many more there are' do
      stub_const('MapLayers::Tools::UnitCoverage::LISTED', 0)
      answer = data('unit_coverage', { 'occurrences_key' => placed(wild_key), 'accessions_key' => placed(bank_key) })
      expect(answer).to include('gaps' => [], 'gaps_not_shown' => 1, 'covered' => [], 'covered_not_shown' => 1)
    end

    it 'refuses to compare results made with different maps' do
      stub_request(:get, %r{\Ahttps://iepnb\.gob\.es/geoserver/recursos_geneticos/wfs\?})
        .to_return(body: File.read(File.join(fixtures, 'provinces.geojson')))
      error, text = call('unit_coverage', { 'occurrences_key' => placed(wild_key),
                                            'accessions_key' => placed(bank_key, regions) })
      expect(error).to be(true)
      expect(text).to start_with('Error: The two results used different maps')
    end

    it 'refuses a key that is not an assign_units result' do
      expect(call('unit_coverage', { 'occurrences_key' => wild_key, 'accessions_key' => placed(bank_key) }))
        .to eq([true, 'Error: occurrences_key is not an assign_units result. Give the key assign_units returned.'])
    end
  end
end
