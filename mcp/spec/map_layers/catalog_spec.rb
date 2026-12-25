require_relative '../spec_helper'
require_relative 'draft_index'

RSpec.describe MapLayers::Catalog do
  before do
    described_class.clear_cache
    DraftIndex.stub(self)
  end

  def layer(name) = described_class.find("#{DraftIndex::BASE}#{name}")

  it 'finds every layer in the draft catalogue' do
    expect(described_class.all.map(&:unit_kind))
      .to contain_exactly('province', 'province', 'municipality', 'municipality', 'Natura 2000 site',
                          'potential vegetation series',
                          'potential vegetation series', 'potential vegetation series', 'provenance region',
                          'mean annual precipitation (mm)',
                          # The sources of elc_map's default variables (0.6.0): CHELSA, SoilGrids, IGN.
                          'mean annual air temperature (degrees C)', 'annual precipitation (mm)',
                          'precipitation of the warmest quarter (mm)', 'silt content of the topsoil, 0-5 cm (g/kg)',
                          'sand content of the topsoil, 0-5 cm (g/kg)',
                          'volumetric water content at 33 kPa, 0-5 cm (10^-3 cm3/cm3)',
                          'volumetric water content at 1500 kPa, 0-5 cm (10^-3 cm3/cm3)', 'elevation (m)')
  end

  it 'reads a WCS asked for in longitude/latitude, with the no-data value its answers use' do
    silt = layer('soilgrids-silt-0-5cm').distributions.first
    expect([silt.kind, silt.coverage, silt.no_data, silt.crs])
      .to eq([:wcs, 'silt_0-5cm_mean', 0.0, 'http://www.opengis.net/def/crs/EPSG/0/4326'])
    expect(silt.url).to eq('https://maps.isric.org/mapserv?map=/map/silt.map')
    expect(layer('chelsa-bio1').distributions.first.kind).to eq(:geotiff)
    expect(layer('chelsa-bio1')).to be_measurement
  end

  it "reads a layer's own record: title, licence, publisher's name, area covered" do
    provinces = layer('gadm-esp-2')
    expect(provinces.to_h).to include(title: 'Spain: provinces (GADM 4.1, level 2)', unit_kind: 'province',
                                      license: 'https://gadm.org/license.html', publisher_name: 'GADM',
                                      bbox: [-18.2, 27.6, 4.4, 43.8],
                                      themes: ['http://inspire.ec.europa.eu/theme/au'],
                                      alternatives: ["#{DraftIndex::BASE}geoboundaries-esp-adm2"])
  end

  it 'reads each distribution and works out its kind from standard DCAT terms' do
    kinds = layer('gadm-esp-4').distributions.to_h { |d| [d.iri.split('#').last, [d.kind, d.zipped?]] }
    expect(kinds).to eq('gadm-esp-4-shp' => [:shapefile, true], 'gadm-esp-4-geojson' => [:geojson, true])
    expect(layer('provenance-regions-es').distributions.first.kind).to eq(:wfs)
    expect(layer('precipitation-es').distributions.map(&:kind)).to contain_exactly(:wcs, :wms)
  end

  it 'reads what a grid gives, and the coverage a WCS distribution names' do
    rain = layer('precipitation-es')
    expect(rain.cell_value).to eq(:measurement)
    expect(rain).to be_measurement
    service = rain.distributions.find { |d| d.kind == :wcs }
    expect(service.coverage).to eq('agua__rechid_precipitacion')
    expect(service.url.to_s).to eq('https://gis.miteco.gob.es/geoserver/agua/rechid_precipitacion/wcs')
    expect(layer('gadm-esp-2').cell_value).to be_nil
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
      .to eq(['https://iepnb.gob.es/geoserver/recursos_geneticos/wfs', 'recursos_geneticos:region_procedencia',
              'nombre'])
  end

  it "joins MITECO's two vegetation maps under one parent, and lists the parent instead of its parts" do
    parent = layer('vegetation-series-es')
    expect(parent.parts.map(&:title)).to contain_exactly(
      'Spain (Peninsula and Balearic Islands): potential vegetation series',
      'Spain (Canary Islands): potential vegetation series'
    )
    expect(parent.distributions).to be_empty
    expect(described_class.layers(text: 'vegetation').map(&:title)).to eq(['Spain: potential vegetation series'])
    expect(layer('vegetation-series-canarias').distributions.size).to eq(1) # a part still works alone
  end

  # A record pushed after the cache was loaded (Mark, 2026-12-25: the ELC layers were published while 0.6.0
  # kept serving its 10-minute-old list).
  it 'reloads once for a layer it does not know, at most every REFRESH_ON_MISS seconds' do
    fixtures = File.expand_path('../fixtures/map_layers', __dir__)
    picture = 'https://example.test/layers#picture'
    start = Time.utc(2026, 12, 25, 12)
    expect(described_class.find(picture, now: start)).to be_nil # loads the published records
    DraftIndex.stub(self, extra: [File.join(fixtures, 'wms_only.ttl')]) # then a new one is published
    expect(described_class.find(picture, now: start + 30)).to be_nil # too soon to ask the index again
    expect(described_class.find(picture, now: start + 61)&.title).to eq('Test: a picture only')
    requests = 0
    stub_request(:post, GermplasmIndex::DEFAULT_SPARQL).to_return { requests += 1 and { status: 500 } }
    expect(described_class.find('https://example.test/layers#typo', now: start + 90)).to be_nil
    expect(requests).to eq(0) # reloaded 29 s ago
    expect(described_class.find('https://example.test/layers#typo', now: start + 200)).to be_nil
    expect(requests).to be_positive # asked, failed: the cache is kept
    expect(described_class.find(picture, now: start + 201)).not_to be_nil
  end

  it 'narrows down by area' do
    canaries = [-16.5, 28.2, -16.3, 28.5]
    expect(described_class.layers(covering: canaries, text: 'province').map(&:title))
      .to eq(['Spain: provinces (GADM 4.1, level 2)', 'Spain: provinces (geoBoundaries, from INE)'])
    # In Asia, only the world layers (CHELSA's climate, SoilGrids' soil).
    expect(described_class.layers(covering: [100, 10, 101, 11]).map(&:iri))
      .to all(include('chelsa-').or(include('soilgrids-')))
  end

  it 'narrows down by theme and by words' do
    expect(described_class.layers(theme: 'ps').map(&:unit_kind)).to eq(['Natura 2000 site'])
    expect(described_class.layers(text: 'provinces geoBoundaries').map(&:title))
      .to eq(['Spain: provinces (geoBoundaries, from INE)'])
  end

  it 'asks the index at most once per cache period' do
    described_class.layers(now: Time.utc(2026, 12, 24, 10))
    described_class.layers(now: Time.utc(2026, 12, 24, 10, 5))
    expect(a_request(:post, GermplasmIndex::DEFAULT_SPARQL)).to have_been_made.times(3) # three queries, once
  end

  it 'reads a WKT bounding box, with or without a CRS IRI in front' do
    expect(MapLayers::Geometry.wkt_bbox('<http://www.opengis.net/def/crs/OGC/1.3/CRS84> POLYGON((1 2, 3 4, 1 2))'))
      .to eq([1.0, 2.0, 3.0, 4.0])
    expect(MapLayers::Geometry.wkt_bbox('nonsense')).to be_nil
  end
end
