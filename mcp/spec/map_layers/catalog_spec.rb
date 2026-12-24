require 'sparql'
require 'rdf/turtle'
require_relative '../spec_helper'

# The catalogue's real SPARQL queries, answered from the real draft records
# (map-layers-fdp-draft/catalog.ttl) by an in-memory SPARQL engine standing
# in for the FDP Index. So these specs check the queries, the draft records
# and the regrouping in Ruby together.
module DraftIndex
  DRAFT = File.expand_path('../../../map-layers-fdp-draft/catalog.ttl', __dir__)
  BASE = 'https://wilkinsonlab.github.io/germplasm-net-map-layers/fdp/catalogs/catalog.ttl#'.freeze

  def self.repository
    @repository ||= RDF::Repository.load(DRAFT, format: :ttl)
  end

  # The SPARQL 1.1 JSON results the index would send for this query.
  def self.answer(query)
    solutions = SPARQL.execute(query, repository)
    { head: { vars: solutions.variable_names.map(&:to_s) },
      results: { bindings: solutions.map { |s| s.to_h.transform_values { |v| { value: v.to_s } } } } }.to_json
  end

  def self.stub(spec)
    spec.stub_request(:post, GermplasmIndex::DEFAULT_SPARQL)
        .to_return { |request| { body: answer(URI.decode_www_form(request.body).to_h['query']) } }
  end
end

RSpec.describe MapLayers::Catalog do
  before do
    described_class.clear_cache
    DraftIndex.stub(self)
  end

  def layer(name) = described_class.find("#{DraftIndex::BASE}#{name}")

  it 'finds every layer in the draft catalogue' do
    expect(described_class.layers.map(&:unit_kind))
      .to contain_exactly('province', 'municipality', 'Natura 2000 site', 'potential vegetation series',
                          'potential vegetation series', 'provenance region', 'mean annual precipitation (mm)')
  end

  it "reads a layer's own record: title, licence, publisher's name, area covered" do
    provinces = layer('gadm-esp-2')
    expect(provinces.to_h).to include(title: 'Spain: provinces (GADM 4.1, level 2)', unit_kind: 'province',
                                      license: 'https://gadm.org/license.html', publisher_name: 'GADM',
                                      bbox: [-18.2, 27.6, 4.4, 43.8],
                                      themes: ['http://inspire.ec.europa.eu/theme/au'])
  end

  it 'reads each distribution and works out its kind from standard DCAT terms' do
    kinds = layer('gadm-esp-4').distributions.to_h { |d| [d.iri.split('#').last, [d.kind, d.zipped?]] }
    expect(kinds).to eq('gadm-esp-4-shp' => [:shapefile, true], 'gadm-esp-4-geojson' => [:geojson, true])
    expect(layer('provenance-regions-es').distributions.first.kind).to eq(:wfs)
    expect(layer('precipitation-es').distributions.first.kind).to eq(:wms)
  end

  it 'reads the unit attributes, packaged files and the Natura 2000 filter' do
    natura = layer('natura2000-es').distributions.first
    expect(natura.to_h).to include(unit_attribute: 'SITE_CODE', label_attribute: 'SITE_NAME', filter_attribute: 'TIPO',
                                   filter_values: %w[A B C],
                                   packaged_files: %w[Es_Lic_SCI_Zepa_SPA_Mac_202412.shp
                                                      Es_Lic_SCI_Zepa_SPA_Medalpatl_202412.shp])
    expect(natura.selection.where).to eq('TIPO' => %w[A B C])
  end

  it "reads a WFS distribution's service endpoint and feature type" do
    wfs = layer('provenance-regions-es').distributions.first
    expect([wfs.url, wfs.feature_type, wfs.unit_attribute])
      .to eq(['https://geoserver.iepnb.es/geoserver/recursos_geneticos/wfs', 'recursos_geneticos:region_procedencia',
              'nombre'])
  end

  it 'narrows down by area: points in the Canaries do not need the Peninsula vegetation map' do
    canaries = [-16.5, 28.2, -16.3, 28.5]
    titles = described_class.layers(covering: canaries, text: 'vegetation').map(&:title)
    expect(titles).to eq(['Spain (Canary Islands): potential vegetation series'])
  end

  it 'narrows down by theme and by words' do
    expect(described_class.layers(theme: 'ps').map(&:unit_kind)).to eq(['Natura 2000 site'])
    expect(described_class.layers(text: 'Provinces GADM').map(&:unit_kind)).to eq(['province'])
  end

  it 'asks the index at most once per cache period' do
    described_class.layers(now: Time.utc(2026, 12, 24, 10))
    described_class.layers(now: Time.utc(2026, 12, 24, 10, 5))
    expect(a_request(:post, GermplasmIndex::DEFAULT_SPARQL)).to have_been_made.twice # two queries, once
  end

  it 'reads a WKT bounding box, with or without a CRS IRI in front' do
    expect(MapLayers::Geometry.wkt_bbox('<http://www.opengis.net/def/crs/OGC/1.3/CRS84> POLYGON((1 2, 3 4, 1 2))'))
      .to eq([1.0, 2.0, 3.0, 4.0])
    expect(MapLayers::Geometry.wkt_bbox('nonsense')).to be_nil
  end
end
