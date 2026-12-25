require_relative '../lib/geotiff'

# Serves a local file as a web server would answer Range requests, so the
# HTTP source's chunking and merging are tested without a network.
class LocalRanges < Geotiff::Source::Http
  def initialize(path)
    super("https://example.org/#{File.basename(path)}")
    @bytes = File.binread(path)
  end

  private

  def get_range(from, to, *)
    @requests += 1
    [@bytes.byteslice(from, to - from + 1) || ''.b, @bytes.bytesize]
  end
end

RSpec.describe Geotiff::Source::Http do
  let(:path) { File.join(__dir__, 'fixtures', 'tiles_deflate_int16.tif') }

  it 'reads a raster in parts exactly as from disk' do
    from_disk = Geotiff.open(path) { |r| (0...r.height).map { |i| r.row(i) } }
    remote = Geotiff::Raster.new(LocalRanges.new(path))
    expect((0...remote.height).map { |i| remote.row(i) }).to eq(from_disk)
  end

  it 'fetches the blocks under many points in few requests' do
    source = LocalRanges.new(path)
    raster = Geotiff::Raster.new(source)
    before = source.requests
    points = (0...raster.height).flat_map { |r| (0...raster.width).map { |c| raster.centre(c, r) } }
    expect(raster.values(points).compact.size).to eq(points.size - 2) # two cells are nodata
    expect(source.requests - before).to be <= 1
  end

  it 'merges ranges close together and keeps far ones apart' do
    source = LocalRanges.new(path)
    spans = source.send(:spans, [[0, 10], [70_000, 10], [10_000_000, 10]])
    expect(spans).to eq([[0, 1], [152, 152]])
  end

  it 'gives the bytes asked for across chunk edges' do
    source = LocalRanges.new(path)
    bytes = File.binread(path)
    expect(source.read(10, 100)).to eq(bytes.byteslice(10, 100))
    expect(source.read(bytes.bytesize - 5, 50)).to eq(bytes.byteslice(bytes.bytesize - 5, 5))
  end
end
