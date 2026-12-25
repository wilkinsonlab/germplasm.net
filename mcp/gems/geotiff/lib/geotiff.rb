require_relative 'geotiff/version'
require_relative 'geotiff/source'
require_relative 'geotiff/directory'
require_relative 'geotiff/image'
require_relative 'geotiff/raster'
require_relative 'geotiff/writer'

# Reads values from GeoTIFF files, in pure Ruby (only the standard library's
# zlib). It reads just the parts of a file it needs, so it also works on
# large files and on files read piece by piece from a web server.
#
#   raster = Geotiff.open('precipitation.tif')
#   raster.epsg                      # => 25830
#   raster.value(440_000, 4_474_000)  # => 458 (in the raster's coordinates)
#   raster.values([[x1, y1], [x2, y2]])
#
# It does not reproject: give coordinates in the raster's own system (see
# #epsg). Supported: strips and tiles; no compression, deflate or LZW; the
# horizontal and floating point predictors; 8- to 64-bit integer and 32- or
# 64-bit float cells; either byte order; classic TIFF and BigTIFF.
module Geotiff
  # Anything wrong with a file.
  class Error < StandardError; end
  # A valid file using a feature this reader does not support.
  class Unsupported < Error; end
  # Not a TIFF, or a damaged one.
  class Malformed < Error; end

  # @param path [String] a GeoTIFF on disk
  # @return [Raster]
  def self.open(path)
    raster = Raster.new(Source::File.new(path))
    return raster unless block_given?

    begin
      yield raster
    ensure
      raster.close
    end
  end
end
