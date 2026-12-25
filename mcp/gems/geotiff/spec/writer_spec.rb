require 'tmpdir'
require_relative '../lib/geotiff'

RSpec.describe Geotiff::Writer do
  around do |example|
    Dir.mktmpdir do |dir|
      @dir = dir
      example.run
    end
  end

  def path(name) = File.join(@dir, name)

  def read_back(file)
    Geotiff.open(file) do |raster|
      yield raster, (0...raster.height).flat_map { |r| raster.row(r) }
    end
  end

  Geotiff::Writer::TYPES.each_key do |type|
    it "writes #{type} cells that read back unchanged, with their grid" do
      width = 7
      height = 5
      values = (0...(width * height)).map do |i|
        if type.to_s.start_with?('float')
          (i * 0.5) - 3.25
        else
          i + (type.to_s.start_with?('int') ? -10 : 0)
        end
      end
      file = Geotiff.write(path("#{type}.tif"), values, width: width, height: height, origin: [-9.6, 44.0],
                                                        cell_size: [0.25, 0.5], epsg: 4326, type: type)
      read_back(file) do |raster, cells|
        expect(cells).to eq(values)
        expect(raster.epsg).to eq(4326)
        expect(raster.geographic?).to be(true)
        expect(raster.bounds).to eq([-9.6, 41.5, -7.85, 44.0])
        expect(raster.cell_size).to eq([0.25, 0.5])
      end
    end
  end

  it 'writes nil cells as nodata, which reads back as no value' do
    values = [1, nil, 3, nil, 5, 6]
    file = Geotiff.write(path('nodata.tif'), values, width: 3, height: 2, origin: [0, 2], cell_size: [1, 1],
                                                     epsg: 4326, type: :uint8, nodata: 0)
    read_back(file) do |raster, cells|
      expect(raster.nodata).to eq(0)
      expect(cells).to eq([1, 0, 3, 0, 5, 6])
      expect(raster.values([[0.5, 1.5], [1.5, 1.5], [2.5, 0.5]])).to eq([1, nil, 6])
    end
  end

  it 'records a NaN nodata for floats' do
    file = Geotiff.write(path('nan.tif'), [1.5, nil], width: 2, height: 1, origin: [0, 1], cell_size: [1, 1],
                                                      epsg: 4326, type: :float32, nodata: Float::NAN)
    read_back(file) { |raster, _| expect(raster.values([[0.5, 0.5], [1.5, 0.5]])).to eq([1.5, nil]) }
  end

  it 'writes a projected system as one, and many strips for a large grid' do
    width = 600
    height = 300
    values = Array.new(width * height) { |i| i % 251 }
    file = Geotiff.write(path('utm.tif'), values, width: width, height: height, origin: [400_000, 4_500_000],
                                                  cell_size: [1000, 1000], epsg: 25_830, type: :uint16)
    read_back(file) do |raster, cells|
      expect(raster.epsg).to eq(25_830)
      expect(raster.geographic?).to be(false)
      expect(cells).to eq(values)
      expect(raster.value(400_500, 4_499_500)).to eq(0)
    end
  end

  it 'refuses values that do not fill the grid, and nil cells without a nodata value' do
    expect do
      Geotiff.write(path('x.tif'), [1, 2, 3], width: 2, height: 2, origin: [0, 0], cell_size: [1, 1], epsg: 4326)
    end
      .to raise_error(ArgumentError, /3 values for a 2 x 2 grid/)
    expect do
      Geotiff.write(path('x.tif'), [1, nil], width: 2, height: 1, origin: [0, 0], cell_size: [1, 1], epsg: 4326)
    end
      .to raise_error(ArgumentError, /nodata/)
  end
end
