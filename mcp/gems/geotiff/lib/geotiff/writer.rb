require 'zlib'

module Geotiff
  # Writes a single-band GeoTIFF: a classic little-endian TIFF in strips,
  # deflate-compressed, with the GeoTIFF keys (model type, raster type and
  # EPSG code), the grid (tiepoint and pixel scale) and GDAL's nodata tag,
  # which is what GDAL, QGIS and rasterio need to place and read it.
  #
  #   Geotiff.write('elc.tif', values, width: 1705, height: 973,
  #                 origin: [-9.6001, 44.0082], cell_size: [1 / 120.0, 1 / 120.0],
  #                 epsg: 4326, type: :uint8, nodata: 0)
  #
  # +values+ are the cells row by row from the top left, width * height of
  # them; nil means no data and is written as +nodata+.
  module Writer
    # Cell types: [bits, TIFF SampleFormat (1 unsigned, 2 signed, 3 float), pack code].
    TYPES = {
      uint8: [8, 1, 'C'], int8: [8, 2, 'c'], uint16: [16, 1, 'v'], int16: [16, 2, 's<'],
      uint32: [32, 1, 'V'], int32: [32, 2, 'l<'], float32: [32, 3, 'e'], float64: [64, 3, 'E']
    }.freeze
    # Geographic (longitude and latitude) systems among the usual EPSG codes;
    # any other code is written as a projected system unless told otherwise.
    GEOGRAPHIC = [4326, 4258, 4269, 4230, 4167, 4283, 4674, 4612].freeze
    STRIP_BYTES = 65_536 # raw bytes per strip, about

    SHORT = 3
    LONG = 4
    ASCII = 2
    DOUBLE = 12

    module_function

    # @param path [String] where to write
    # @param values [Array<Numeric, nil>] width * height cells, row by row
    # @param origin [Array(Numeric, Numeric)] x and y of the grid's top left corner
    # @param cell_size [Array(Numeric, Numeric)] width and height of a cell (both positive)
    # @param epsg [Integer] the coordinate system
    # @param type [Symbol] one of TYPES
    # @param nodata [Numeric, nil] written for nil cells, and recorded for readers
    # @param geographic [Boolean] longitude/latitude (true) or projected (false)
    # @return [String] the path
    # @raise [ArgumentError]
    def write(path, values, width:, height:, origin:, cell_size:, epsg:, type: :float32, nodata: nil,
              geographic: GEOGRAPHIC.include?(epsg))
      bits, format, code = TYPES.fetch(type) { raise ArgumentError, "unknown cell type #{type.inspect}" }
      check(values, width, height, cell_size, nodata)
      rows_per_strip = [STRIP_BYTES / [width * bits / 8, 1].max, 1].max
      strips = (0...height).step(rows_per_strip).map do |top|
        rows = [rows_per_strip, height - top].min
        cells = values[top * width, rows * width].map { |v| v.nil? ? nodata : v }
        Zlib::Deflate.deflate(cells.pack("#{code}*"))
      end
      File.binwrite(path, tiff(strips, width: width, height: height, bits: bits, format: format,
                                       rows_per_strip: rows_per_strip, origin: origin, cell_size: cell_size,
                                       keys: geo_keys(epsg, geographic), nodata: nodata))
      path
    end

    def check(values, width, height, cell_size, nodata)
      sizes = [width, height] + cell_size
      raise ArgumentError, 'width, height and cell sizes must be positive' unless sizes.all?(&:positive?)
      raise ArgumentError, "#{values.size} values for a #{width} x #{height} grid" unless values.size == width * height
      return unless nodata.nil? && values.include?(nil)

      raise ArgumentError,
            'some cells are nil: give the nodata value to write for them'
    end

    # GeoKeyDirectory: version 1.1.0, then [key, location, count, value]
    # for each key, in key order. PixelIsArea: the tiepoint is the top left
    # corner of the first cell, not its centre.
    def geo_keys(epsg, geographic)
      keys = [[1024, geographic ? 2 : 1], [1025, 1], [geographic ? 2048 : 3072, epsg]]
      [1, 1, 0, keys.size] + keys.flat_map { |key, value| [key, 0, 1, value] }
    end

    # The file: header, strips, then the directory with its longer values.
    def tiff(strips, width:, height:, bits:, format:, rows_per_strip:, origin:, cell_size:, keys:, nodata:)
      offsets = []
      body = strips.each_with_object(+''.b) do |strip, out|
        offsets << (8 + out.bytesize)
        out << strip
        out << "\0".b if out.bytesize.odd? # word alignment, as TIFF asks
      end
      entries = [
        [256, LONG, [width]], [257, LONG, [height]], [258, SHORT, [bits]], [259, SHORT, [8]],
        [262, SHORT, [1]], [273, LONG, offsets], [277, SHORT, [1]], [278, LONG, [rows_per_strip]],
        [279, LONG, strips.map(&:bytesize)], [284, SHORT, [1]], [339, SHORT, [format]],
        [33_550, DOUBLE, [cell_size[0], cell_size[1], 0.0]],
        [33_922, DOUBLE, [0.0, 0.0, 0.0, origin[0], origin[1], 0.0]],
        [34_735, SHORT, keys]
      ]
      entries << [42_113, ASCII, "#{number_text(nodata)}\0"] unless nodata.nil?
      ifd_at = 8 + body.bytesize
      ['II', 42, ifd_at].pack('a2vV') + body + directory(entries, ifd_at)
    end

    # The image file directory: count, 12-byte entries, next-directory 0,
    # then the values that do not fit in an entry's 4 bytes.
    def directory(entries, at)
      extra_at = at + 2 + (entries.size * 12) + 4
      extra = +''.b
      packed = entries.map do |tag, type, value|
        bytes = pack_values(type, value)
        count = type == ASCII ? value.bytesize : value.size
        if bytes.bytesize <= 4
          [tag, type, count].pack('vvV') + bytes.ljust(4, "\0")
        else
          extra << "\0".b if extra.bytesize.odd?
          offset = extra_at + extra.bytesize
          extra << bytes
          [tag, type, count, offset].pack('vvVV')
        end
      end
      [entries.size].pack('v') + packed.join + [0].pack('V') + extra
    end

    def pack_values(type, value)
      case type
      when SHORT then value.pack('v*')
      when LONG then value.pack('V*')
      when DOUBLE then value.pack('E*')
      when ASCII then value.b
      end
    end

    # GDAL's nodata text: "0", "-9999", "nan".
    def number_text(value)
      return 'nan' if value.is_a?(Float) && value.nan?

      value == value.to_i ? value.to_i.to_s : value.to_s
    end
  end

  # @see Writer.write
  def self.write(path, values, **options)
    Writer.write(path, values, **options)
  end
end
