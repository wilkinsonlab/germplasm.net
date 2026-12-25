require_relative '../spec_helper'

# The shapefile reader and the point index on the fixtures written by
# spec/fixtures/map_layers/make_fixtures.py: the test squares in ETRS89 /
# UTM zone 30 (one unit = 1 km, from 440000 E 4470000 N), as MITECO
# publishes its vegetation series, with a null shape as the fourth record.
RSpec.describe MapLayers::Shapefile do
  dir = File.expand_path('../fixtures/map_layers/series_p', __dir__)
  shp = File.join(dir, 'Series_p.shp')
  dbf = File.join(dir, 'Series_p.dbf')
  utm = ->(x, y) { [440_000 + (1000 * x), 4_470_000 + (1000 * y)] }

  def read(shp, dbf, **selection)
    MapLayers::Shapefile.new(shp, dbf, MapLayers::Selection.new(keep: %w[SERIES], **selection),
                             encoding: MapLayers::Shapefile.encoding(nil, dbf)).to_a
  end

  it 'reads each polygon with every ring, keeps the attributes asked for, and skips null shapes' do
    features = read(shp, dbf)
    expect(features.map { |f| f.properties['SERIES'] }).to eq(%w[Peña-1 Islas-2 Solapé-3])
    holey, islands = features
    expect(holey.rings.size).to eq(2) # the outer ring and the hole
    expect(islands.rings.size).to eq(2) # two squares, one unit
    expect(holey.bbox).to eq([440_000.0, 4_470_000.0, 450_000.0, 4_480_000.0])
    expect(holey.rings.first.first(4)).to eq([440_000.0, 4_470_000.0, 440_000.0, 4_480_000.0])
  end

  it 'reads only the records whose box is near the points' do
    near_islands = [*utm.call(19, -1), *utm.call(33, 3)]
    expect(read(shp, dbf, within: near_islands).map { |f| f.properties['SERIES'] }).to eq(%w[Islas-2])
    expect(read(shp, dbf, within: [0, 0, 10, 10])).to eq([]) # nowhere near: the file header says so
  end

  it "applies the record's filter (as for Natura 2000's TIPO)" do
    expect(read(shp, dbf, filter: { 'TIPO' => %w[A B] }).map { |f| f.properties['SERIES'] }).to eq(%w[Peña-1 Islas-2])
  end

  it 'refuses shapefiles of points or lines, which have no inside, and files that are not shapefiles' do
    expect { read(File.join(dir, 'Points.shp'), File.join(dir, 'Points.dbf')) }
      .to raise_error(MapLayers::Unsupported, /point shapes, which have no inside/)
    expect { read(File.join(dir, 'Series_p.prj'), dbf) }.to raise_error(ArgumentError, /not a shapefile/)
  end

  describe '.encoding' do
    it 'takes the .cpg file first' do
      expect(described_class.encoding("UTF-8\n", dbf)).to eq('UTF-8')
      expect(described_class.encoding('1252', dbf)).to eq('Windows-1252')
    end

    it "then the .dbf header's code page byte (0x59: Windows-1252)" do
      expect(described_class.encoding(nil, File.join(dir, 'Series_p_ldid59.dbf'))).to eq('cp1252')
    end

    it 'then the bytes: strict UTF-8 when they are valid UTF-8, Windows-1252 when not' do
      expect(described_class.encoding(nil, File.join(dir, 'Series_p_utf8.dbf'))).to eq('UTF-8')
      expect(described_class.encoding(nil, dbf)).to eq('Windows-1252')
    end

    it 'gives the same names whichever way the encoding was found' do
      %w[Series_p.dbf Series_p_ldid59.dbf Series_p_utf8.dbf].each do |name|
        expect(read(shp, File.join(dir, name)).map { |f| f.properties['SERIES'] }).to eq(%w[Peña-1 Islas-2 Solapé-3])
      end
    end
  end

  describe MapLayers::PointIndex do
    point = Struct.new(:longitude, :latitude)
    # Converted from the squares' UTM numbers with PROJ (EPSG:25830 to EPSG:4326).
    points = [point.new(-3.683445, 40.396585), # in Holey
              point.new(-3.648356, 40.423814), # in Holey's hole
              point.new(-3.341686, 40.389091), # on the second island
              point.new(-3.601527, 40.460104), # in Holey and Overlap
              point.new(-3.530478, 40.424415)] # in nothing

    it 'finds the points inside each unit, in the layer\'s own coordinates' do
      projection = MapLayers::Projection.from_wkt(File.read(File.join(dir, 'Series_p.prj')))
      index = described_class.new(points, projection)
      inside = read(shp, dbf).to_h { |f| [f.properties['SERIES'], index.inside(f).sort] }
      expect(inside).to eq('Peña-1' => [0, 3], 'Islas-2' => [2], 'Solapé-3' => [3])
    end

    it 'gives the same answer through edge strips as edge by edge, on every point of a fine grid' do
      read(shp, dbf).each do |feature|
        strips = MapLayers::EdgeStrips.new(feature)
        x0, y0, x1, y1 = feature.bbox
        (0..40).each do |i|
          (0..40).each do |j|
            x = x0 - 500 + ((x1 - x0 + 1000) * i / 40.0)
            y = y0 - 500 + ((y1 - y0 + 1000) * j / 40.0) + 0.5 # off the grid lines the squares are drawn on
            expect(strips.contains?(x, y)).to eq(MapLayers::Geometry.contains?(feature, x, y))
          end
        end
      end
    end

    it 'also handles a unit covering more squares than there are points' do
      big = MapLayers::Feature.new({}, [[-10.0, 35.0, 5.0, 35.0, 5.0, 44.0, -10.0, 44.0]], [-10.0, 35.0, 5.0, 44.0])
      expect(described_class.new(points, MapLayers::Projection::LonLat).inside(big).sort).to eq([0, 1, 2, 3, 4])
    end
  end
end
