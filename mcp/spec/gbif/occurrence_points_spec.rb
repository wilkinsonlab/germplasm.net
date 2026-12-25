require 'rdf/trig'
require_relative '../spec_helper'

# occurrence_points through the MCP handler. GBIF is stubbed: the name
# match, GADM's area search, and the occurrence search page by page.
RSpec.describe 'occurrence_points' do
  let(:api) { 'https://api.gbif.org/v1' }
  ldp = { 'LDP_HOST' => 'http://ldp.test', 'LDP_USERNAME' => 'germplasm', 'LDP_PASSWORD' => 'secret',
          'LDP_FOLDER' => 'DAV/home/germplasm/gbif' }

  let(:saved) { {} }

  # A GBIF record, in Madrid, numbered.
  def record(number, basis = 'HUMAN_OBSERVATION')
    { 'key' => number, 'decimalLatitude' => 40.4 + (number / 1000.0), 'decimalLongitude' => -3.7,
      'basisOfRecord' => basis, 'scientificName' => 'Papaver rhoeas L.', 'year' => 2020, 'countryCode' => 'ES',
      'datasetKey' => "ds-#{number % 2}",
      'gadm' => { 'level1' => { 'name' => 'Comunidad de Madrid' }, 'level2' => { 'name' => 'Madrid' } } }
  end

  # The occurrence search: +count+ records, served page by page.
  def stub_occurrences(count, records)
    stub_request(:get, %r{\A#{api}/occurrence/search\?}).to_return do |request|
      query = URI.decode_www_form(request.uri.query).group_by(&:first).transform_values { |v| v.map(&:last) }
      offset = query['offset'].first.to_i
      page = records[offset, query['limit'].first.to_i] || []
      { body: JSON.generate('count' => count, 'endOfRecords' => offset + page.size >= count, 'results' => page),
        headers: { 'Content-Type' => 'application/json' } }
    end
  end

  def call(arguments)
    result = Mcp::Server.handle({ 'jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
                                  'params' => { 'name' => 'occurrence_points', 'arguments' => arguments } })[:result]
    [result[:isError], result[:content].first[:text]]
  end

  def data(arguments)
    error, text = call(arguments)
    raise "tool error: #{text}" if error

    JSON.parse(text)
  end

  around { |example| with_env(ldp) { example.run } }

  before do
    stub_request(:get, "#{api}/species/match?kingdom=Plantae&name=Papaver%20rhoeas")
      .to_return(body: JSON.generate('usageKey' => 2_888_443, 'scientificName' => 'Papaver rhoeas L.',
                                     'matchType' => 'EXACT'))
    stub_request(:get, "#{api}/geocode/gadm/search?limit=20&q=Comunidad%20de%20Madrid")
      .to_return(body: JSON.generate('results' => [{ 'id' => 'ESP.8_1', 'name' => 'Comunidad de Madrid',
                                                     'gadmLevel' => 1, 'variantName' => ['Madrid'],
                                                     'higherRegions' => [{ 'id' => 'ESP', 'name' => 'Spain' }] }]))
    stub_request(:put, %r{\Ahttp://ldp\.test/}).to_return do |req|
      saved[req.uri.path.split('.').last] = req.body
      { status: 201 }
    end
  end

  it 'saves every point of every page, and answers with a summary and the key' do
    records = (1..650).map { |n| record(n, n <= 600 ? 'HUMAN_OBSERVATION' : 'PRESERVED_SPECIMEN') }
    records[10]['decimalLatitude'] = nil
    stub_occurrences(650, records)
    answer = data('species_name' => 'Papaver rhoeas', 'areas' => ['Comunidad de Madrid'])

    expect(answer['species']).to eq('asked' => 'Papaver rhoeas', 'gbif_taxon_key' => 2_888_443,
                                    'gbif_name' => 'Papaver rhoeas L.')
    expect(answer['summary']).to include('gbif_records' => 650, 'points' => 649, 'capped' => false, 'datasets' => 2,
                                         'by_basis_of_record' => { 'HUMAN_OBSERVATION' => 599,
                                                                   'PRESERVED_SPECIMEN' => 50 })
    expect(answer['summary']['areas']).to eq([{ 'asked' => 'Comunidad de Madrid', 'filter' => %w[gadmGid ESP.8_1],
                                                'name' => 'Comunidad de Madrid, Spain', 'level' => 1 }])
    expect(answer['summary']['gbif_portal']).to include('taxon_key=2888443', 'gadm_gid=ESP.8_1')
    expect(answer).not_to have_key('points')
    lines = saved['csv'].lines
    expect(lines.first.chomp).to eq('id,latitude,longitude,scientific_name,basis_of_record,year,' \
                                    'coordinate_uncertainty_m,country_code,gadm_level1,gadm_level2,dataset_key')
    expect(lines.size).to eq(650) # a header and 649 points
    expect(a_request(:get,
                     %r{/occurrence/search\?.*gadmGid=ESP\.8_1.*occurrenceStatus=PRESENT})).to have_been_made.times(3)
  end

  it 'credits GBIF and every dataset in its nanopub' do
    stub_occurrences(2, [record(1), record(2)])
    data('species_name' => 'Papaver rhoeas', 'areas' => ['ES'])
    graph = RDF::Repository.new << RDF::TriG::Reader.new(saved['trig'])
    used = graph.statements.select { |s| s.predicate.to_s.end_with?('prov#used') }.map { |s| s.object.to_s }
    expect(used).to include('https://www.gbif.org/dataset/ds-0', 'https://www.gbif.org/dataset/ds-1')
    expect(used.find { |u| u.start_with?("#{api}/occurrence/search") }).to include('country=ES')
    rights = graph.statements.find { |s| s.predicate.to_s.end_with?('terms/rights') }.object.to_s
    expect(rights).to start_with('Occurrence data from GBIF.org').and include('from 2 datasets')
  end

  it 'saves at most MAX_POINTS, and says the rest were left out' do
    stub_const('Gbif::Tools::OccurrencePoints::MAX_POINTS', 300)
    stub_occurrences(650, (1..650).map { |n| record(n) })
    answer = data('species_name' => 'Papaver rhoeas', 'areas' => ['ESP.8_1'])
    expect(answer['summary']).to include('gbif_records' => 650, 'points' => 300, 'capped' => true)
    expect(answer['notes'].first).to start_with('GBIF holds 650 records here; only the first 300 were saved')
  end

  it 'says which area an ambiguous name was taken to be' do
    stub_request(:get, "#{api}/geocode/gadm/search?limit=20&q=Madrid")
      .to_return(body: JSON.generate('results' => [
                                       { 'id' => 'ESP.8.1_1', 'name' => 'Madrid', 'gadmLevel' => 2 },
                                       { 'id' => 'ESP.8_1', 'name' => 'Comunidad de Madrid', 'gadmLevel' => 1,
                                         'variantName' => ['Madrid'] },
                                       { 'id' => 'COL.15.55_2', 'name' => 'Madrid', 'gadmLevel' => 2 }
                                     ]))
    stub_occurrences(1, [record(1)])
    answer = data('species_name' => 'Papaver rhoeas', 'areas' => ['Madrid'])
    expect(answer['summary']['areas'].first['filter']).to eq(%w[gadmGid ESP.8_1])
    expect(answer['notes'].first).to include('"Madrid" was taken to be Comunidad de Madrid (ESP.8_1)',
                                             'Madrid (ESP.8.1_1)', 'Madrid (COL.15.55_2)')
  end

  it 'refuses a name GBIF does not know, and an area GADM does not know' do
    stub_request(:get, "#{api}/species/match?kingdom=Plantae&name=Papaver%20nonsensica")
      .to_return(body: JSON.generate('matchType' => 'NONE'))
    stub_request(:get, "#{api}/geocode/gadm/search?limit=20&q=Atlantis").to_return(body: '{"results":[]}')
    expect(call('species_name' => 'Papaver nonsensica', 'areas' => ['ES']).last)
      .to start_with('Error: GBIF does not know the name "Papaver nonsensica"')
    expect(call('species_name' => 'Papaver rhoeas', 'areas' => ['Atlantis']).last)
      .to start_with('Error: GADM knows no area called "Atlantis"')
  end

  it 'says GBIF is down when it is' do
    stub_request(:get, %r{\A#{api}/occurrence/search\?}).to_return(status: 503)
    error, text = call('species_name' => 'Papaver rhoeas', 'areas' => ['ES'])
    expect(error).to be(true)
    expect(text).to include('GBIF (api.gbif.org) failed', 'a problem at GBIF, not in Germplasm.NET')
  end
end
