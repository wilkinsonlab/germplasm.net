require 'tmpdir'
require_relative '../spec_helper'

# The map engine on the tiny layer in spec/fixtures/map_layers (see
# make_fixtures.py there): "Holey" (a square with a hole), "Islands" (two
# separate squares, one unit) and "Overlap" (overlapping Holey's corner).
module MapLayerFixtures
  DIR = File.expand_path('../fixtures/map_layers', __dir__)

  def self.path(name) = File.join(DIR, name)
  def self.geojson = File.read(path('squares.geojson'))
end

RSpec.describe MapLayers::Geometry do
  def feature(name)
    MapLayers::GeoJson.features(MapLayerFixtures.geojson, MapLayers::Selection.new(keep: %w[name]))
                      .find { |f| f.properties['name'] == name }
  end

  it 'finds a point inside a plain polygon' do
    expect(described_class.contains?(feature('Holey'), 1.0, 1.0)).to be(true)
  end

  it 'leaves out a point in a hole (two crossings: even)' do
    expect(described_class.contains?(feature('Holey'), 5.0, 5.0)).to be(false)
  end

  it 'finds a point on either island of a multipart unit' do
    islands = feature('Islands')
    expect(described_class.contains?(islands, 21.0, 1.0)).to be(true)
    expect(described_class.contains?(islands, 31.0, 1.0)).to be(true)
    expect(described_class.contains?(islands, 25.0, 1.0)).to be(false)
  end

  it 'leaves out points outside the bounding box without testing the rings' do
    expect(described_class.contains?(feature('Holey'), -1.0, 5.0)).to be(false)
  end

  it 'gives the bounding box of every ring' do
    expect(feature('Islands').bbox).to eq([20.0, 0.0, 32.0, 2.0])
  end
end

RSpec.describe MapLayers::GeoJson do
  it 'reads polygons and multipolygons and skips points' do
    names = described_class.features(MapLayerFixtures.geojson, MapLayers::Selection.new(keep: %w[name]))
                           .map { |f| f.properties['name'] }
    expect(names).to eq(%w[Holey Islands Overlap])
  end

  it 'keeps only the attributes asked for, as strings' do
    first = described_class.features(MapLayerFixtures.geojson, MapLayers::Selection.new(keep: %w[name code])).first
    expect(first.properties).to eq('name' => 'Holey', 'code' => '1')
  end

  it 'applies an attribute filter (the Natura 2000 TIPO rule)' do
    selection = MapLayers::Selection.new(keep: %w[name], filter: { 'TIPO' => %w[A B C] })
    expect(described_class.features(MapLayerFixtures.geojson, selection).map { |f| f.properties['name'] })
      .to eq(%w[Holey Islands])
  end

  it 'drops features far from the points' do
    selection = MapLayers::Selection.new(keep: %w[name], within: [19.0, -1.0, 40.0, 5.0])
    expect(described_class.features(MapLayerFixtures.geojson, selection).map { |f| f.properties['name'] })
      .to eq(%w[Islands])
  end

  it 'reads a bare geometry' do
    polygon = { type: 'Polygon', coordinates: [[[0, 0], [1, 0], [1, 1], [0, 0]]] }.to_json
    expect(described_class.features(polygon, MapLayers::Selection.new).size).to eq(1)
  end

  it 'says when the text is not GeoJSON' do
    expect { described_class.features('<html>', MapLayers::Selection.new) }
      .to raise_error(ArgumentError, /not GeoJSON/)
  end
end

# Which points lie in which unit (PointIndex, which replaced Locator in 0.4.0), on the
# GeoJSON fixture in longitude/latitude; the shapefile case is in shapefile_spec.rb.
RSpec.describe MapLayers::PointIndex do
  point = Struct.new(:longitude, :latitude)
  # In Holey; in Holey and Overlap; in Holey's hole; between the islands; on an island; off the map.
  points = [point.new(2.0, 2.0), point.new(9.0, 9.0), point.new(5.0, 5.0), point.new(25.0, 1.0),
            point.new(31.0, 1.0), point.new(-50.0, 40.0)]
  features = MapLayers::GeoJson.features(MapLayerFixtures.geojson, MapLayers::Selection.new(keep: %w[name]))

  def inside_each(features, index) = features.to_h { |f| [f.properties['name'], index.inside(f).sort] }

  it 'finds the points in each unit: holes left out, overlaps in both, islands as one unit' do
    index = described_class.new(points, MapLayers::Projection::LonLat)
    expect(inside_each(features, index)).to eq('Holey' => [0, 1], 'Overlap' => [1], 'Islands' => [4])
  end

  it 'gives the same answer when a unit covers more squares than hold points (a unit as large as the country)' do
    tiny = Struct.new(:square_size) { def forward(lon, lat) = [lon, lat] }.new(0.01)
    expect(inside_each(features, described_class.new(points, tiny)))
      .to eq('Holey' => [0, 1], 'Overlap' => [1], 'Islands' => [4])
  end
end

RSpec.describe MapLayers::Unzip do
  let(:zip) { MapLayerFixtures.path('squares.json.zip') }
  let(:names) { described_class.names(zip) }

  it 'lists the members, without folder entries' do
    expect(names).to eq(%w[layers/Squares.geojson README.txt])
  end

  it 'finds a member by the end of its path, ignoring case' do
    expect(described_class.find(names, 'squares.geojson')).to eq('layers/Squares.geojson')
    expect(described_class.find(names, 'missing.shp')).to be_nil
  end

  it 'extracts a deflated member exactly' do
    Dir.mktmpdir do |dir|
      out = described_class.extract(zip, 'layers/Squares.geojson', File.join(dir, 'out.json'))
      expect(File.read(out)).to eq(MapLayerFixtures.geojson)
    end
  end

  it 'extracts a stored member exactly' do
    Dir.mktmpdir do |dir|
      out = described_class.extract(zip, 'README.txt', File.join(dir, 'readme'))
      expect(File.read(out)).to eq("Test layer for germplasm.net map_layers specs.\n")
    end
  end

  it 'refuses a file that is not a zip' do
    expect { described_class.names(MapLayerFixtures.path('squares.geojson')) }
      .to raise_error(ArgumentError, /not a zip/)
  end

  it 'notices a damaged member, which rubyzip alone does not, and leaves no half-written file' do
    Dir.mktmpdir do |dir|
      bad = File.join(dir, 'bad.zip')
      bytes = File.binread(zip)
      bytes[bytes.index('Test layer')] = 'X'
      File.binwrite(bad, bytes)
      out = File.join(dir, 'out')
      expect { described_class.extract(bad, 'README.txt', out) }.to raise_error(ArgumentError, /checksum/)
      expect(File.exist?(out)).to be(false)
    end
  end
end
