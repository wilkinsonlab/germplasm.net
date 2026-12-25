require 'json'
require_relative '../lib/geotiff'

FIXTURES = File.join(__dir__, 'fixtures')
EXPECTED = JSON.parse(File.read(File.join(FIXTURES, 'expected.json')))

RSpec.describe Geotiff do
  def fixture(name) = File.join(FIXTURES, "#{name}.tif")

  # GDAL (rasterio) wrote each fixture and read it back into expected.json.
  EXPECTED.each do |name, want|
    describe "#{name}.tif" do
      it 'has the grid and coordinate system GDAL gives it' do
        Geotiff.open(fixture(name)) do |raster|
          expect(raster.epsg).to eq(want['epsg'])
          expect([raster.width, raster.height]).to eq([want['width'], want['height']])
          raster.cell_size.zip(want['cell_size']).each { |ours, theirs| expect(ours).to be_within(1e-12).of(theirs) }
          raster.bounds.zip(want['bounds']).each { |ours, theirs| expect(ours).to be_within(1e-9).of(theirs) }
          expect(raster.scale).to be_within(1e-12).of(want['scale'])
          expect(raster.offset).to be_within(1e-12).of(want['offset'])
        end
      end

      it 'reads every cell as GDAL does' do
        Geotiff.open(fixture(name)) do |raster|
          rows = (0...raster.height).map { |r| raster.row(r).map { |v| v.respond_to?(:nan?) && v.nan? ? nil : v } }
          expect(rows).to eq(want['cells'])
        end
      end

      it 'gives the value at cell centres, as measurements' do
        Geotiff.open(fixture(name)) do |raster|
          points = [[0, 0], [5, 3], [16, 15], [36, 22], [2, 3]].map { |c, r| raster.centre(c, r) }
          expected = [[0, 0], [5, 3], [16, 15], [36, 22], [2, 3]].map do |c, r|
            raw = want['cells'][r][c]
            nodata = want['nodata']
            raw.nil? || raw == nodata ? nil : (raw * want['scale']) + want['offset']
          end
          raster.values(points).zip(expected).each do |ours, theirs|
            theirs.nil? ? expect(ours).to(be_nil) : expect(ours).to(be_within(1e-9).of(theirs))
          end
        end
      end
    end
  end

  it 'reads nodata and skips it' do
    Geotiff.open(fixture('tiles_deflate_int16')) do |raster|
      expect(raster.nodata).to eq(-9999)
      expect(raster.value(*raster.centre(3, 2))).to be_nil
      expect(raster.value(*raster.centre(4, 2))).not_to be_nil
    end
  end

  it 'gives nil outside the grid' do
    Geotiff.open(fixture('strips_none_int16_le')) do |raster|
      expect(raster.value(429_999, 4_484_000)).to be_nil
      expect(raster.value(430_001, 4_484_999)).not_to be_nil
      expect(raster.value(430_001, 4_485_001)).to be_nil
    end
  end

  it 'applies scale and offset (as CHELSA stores temperatures)' do
    Geotiff.open(fixture('scaled_uint16')) do |raster|
      raw = EXPECTED['scaled_uint16']['cells'][0][0]
      expect(raster.value(*raster.centre(0, 0))).to be_within(1e-9).of((raw * 0.1) - 273.15)
    end
  end

  it 'reads the first band of a multi-band file' do
    Geotiff.open(fixture('three_bands')) do |raster|
      expect(raster.row(0)).to eq(EXPECTED['three_bands']['cells'][0])
    end
  end

  it 'moves a grid registered at cell centres to its corners' do
    Geotiff.open(fixture('pixel_is_point')) do |raster|
      expect(raster.keys[Geotiff::Raster::RASTER_TYPE]).to eq(2)
      expect(raster.bounds).to eq(EXPECTED['pixel_is_point']['bounds'])
    end
  end

  it 'refuses compression it cannot read, saying which' do
    expect { Geotiff.open(fixture('packbits_unsupported')) }
      .to raise_error(Geotiff::Unsupported, /PackBits compression is not supported/)
  end

  it 'refuses a TIFF that is not georeferenced' do
    expect { Geotiff.open(fixture('plain_tiff')) }.to raise_error(Geotiff::Unsupported, /not georeferenced/)
  end

  it 'refuses what is not a TIFF' do
    expect { Geotiff::Raster.new(Geotiff::Source::Bytes.new('{"not": "a tiff"}')) }
      .to raise_error(Geotiff::Malformed, /not a TIFF/)
  end

  describe 'a real file: MITECO precipitation around Madrid, from its WCS' do
    # agua__rechid_precipitacion, 20 x 20 km from GeoServer's GetCoverage
    # (CC BY 4.0, MITECO). rasterio reads 458 mm at 440000, 4474000.
    it 'reads what rasterio reads' do
      Geotiff.open(fixture('miteco_precipitation_madrid')) do |raster|
        expect(raster.epsg).to eq(25_830)
        expect(raster.nodata).to eq(-9999)
        expect(raster.value(440_000, 4_474_000)).to eq(458)
        expect(raster.row(0).first(6)).to eq([439, 422, 421, 412, 445, 495])
      end
    end
  end
end
