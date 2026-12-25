module Geotiff
  # A georeferenced raster: its grid, its coordinate system, and the values
  # of its first band.
  #
  # Coordinates are always in the raster's own system (#epsg): longitude and
  # latitude for a geographic raster, metres for a projected one. A grid
  # must be "north up" (no rotation), as virtually all published rasters are.
  class Raster
    PIXEL_SCALE = 33_550
    TIEPOINT = 33_922
    TRANSFORMATION = 34_264
    GEO_KEYS = 34_735
    GEO_DOUBLES = 34_736
    GEO_ASCII = 34_737
    GDAL_METADATA = 42_112
    GDAL_NODATA = 42_113

    # GeoTIFF keys used here.
    MODEL_TYPE = 1024
    RASTER_TYPE = 1025
    CITATION = 1026
    GEOGRAPHIC_TYPE = 2048
    PROJECTED_TYPE = 3072
    USER_DEFINED = 32_767
    PIXEL_IS_POINT = 2

    attr_reader :epsg, :nodata, :scale, :offset, :keys

    # @param source [#read] see Source
    # @raise [Unsupported, Malformed]
    def initialize(source)
      @source = source
      directory = Directory.new(source)
      @tags = directory.tags
      @image = Image.new(source, @tags, little_endian: directory.little_endian)
      @keys = geo_keys
      @epsg = find_epsg
      @x0, @dx, @y0, @dy = grid
      @nodata = parse_nodata(@tags[GDAL_NODATA])
      @scale, @offset = scale_and_offset(@tags[GDAL_METADATA])
    end

    def width = @image.width
    def height = @image.height

    # Is it in longitude and latitude (GeoTIFF model type 2)?
    def geographic?
      @keys[MODEL_TYPE] == 2
    end

    # The size of a cell, [x, y], in the raster's units (both positive).
    def cell_size
      [@dx, @dy]
    end

    # [min_x, min_y, max_x, max_y], the outer edges of the grid.
    def bounds
      [@x0, @y0 - (height * @dy), @x0 + (width * @dx), @y0]
    end

    # The x and y of a cell's centre.
    def centre(col, row)
      [@x0 + ((col + 0.5) * @dx), @y0 - ((row + 0.5) * @dy)]
    end

    # The cell under a point: [column, row], or nil outside the grid.
    def cell(x, y)
      col = ((x - @x0) / @dx).floor
      row = ((@y0 - y) / @dy).floor
      return unless col.between?(0, width - 1) && row.between?(0, height - 1)

      [col, row]
    end

    # The value at a point: scaled (see #scale, #offset); nil outside the
    # grid or where there is no data.
    def value(x, y)
      values([[x, y]]).first
    end

    # The values at many points, in their order. Each block of the file
    # (strip or tile) is read and decoded at most once, however many points
    # fall in it, and is let go before the next.
    # @param points [Array<Array(Numeric, Numeric)>] [[x, y], ...]
    # @return [Array<Numeric, nil>]
    def values(points)
      out = Array.new(points.size)
      by_block = Hash.new { |hash, key| hash[key] = [] }
      points.each_with_index do |(x, y), i|
        where = cell(x, y) or next
        block, col, row = @image.locate(*where)
        by_block[block] << [i, (row * @image.block_width) + col]
      end
      prefetch(by_block.keys)
      by_block.each do |block, wanted|
        cells = @image.block(block)
        wanted.each { |i, at| out[i] = interpret(cells[at]) }
      end
      out
    end

    # Raw cell values of a whole row of the grid, unscaled, nodata kept.
    # @return [Array<Numeric>]
    def row(index)
      raise ArgumentError, "row #{index} is outside the grid" unless index.between?(0, height - 1)

      (0...@image.blocks_across).flat_map do |across|
        block, _, in_block = @image.locate(across * @image.block_width, index)
        cells = @image.block(block)
        start = in_block * @image.block_width
        cells[start, [@image.block_width, width - (across * @image.block_width)].min]
      end
    end

    # A raw cell value as a measurement: nil for nodata, else scaled.
    def interpret(raw)
      return if raw.nil? || nodata?(raw)

      @scale == 1 && @offset.zero? ? raw : (raw * @scale) + @offset
    end

    def nodata?(raw)
      return raw.respond_to?(:nan?) && raw.nan? if @nodata.nil?
      return raw.respond_to?(:nan?) && raw.nan? if @nodata.nan?

      raw == @nodata
    end

    def close
      @source.close
    end

    # Lets a remote source fetch these blocks in few requests.
    def prefetch(blocks)
      return unless @source.respond_to?(:prefetch)

      @source.prefetch(blocks.map { |block| @image.block_range(block) })
    end

    private

    # {key => value} from the GeoTIFF key directory: numbers, or strings for
    # keys kept in the ASCII tag.
    def geo_keys
      directory = @tags[GEO_KEYS]
      raise Unsupported, 'the file has no GeoTIFF keys: it is a TIFF, but not georeferenced' unless directory

      count = directory[3]
      (0...count).to_h do |i|
        key, location, number, value = directory[4 + (i * 4), 4]
        [key, key_value(location, number, value)]
      end
    end

    def key_value(location, number, value)
      case location
      when 0 then value
      when GEO_DOUBLES then number == 1 ? Array(@tags[GEO_DOUBLES])[value] : Array(@tags[GEO_DOUBLES])[value, number]
      when GEO_ASCII then @tags[GEO_ASCII].to_s[value, number].to_s.sub(/\|\z/, '')
      end
    end

    # The EPSG code of the coordinate system, or nil if it is user-defined.
    def find_epsg
      code = geographic? ? @keys[GEOGRAPHIC_TYPE] : @keys[PROJECTED_TYPE]
      code if code.is_a?(Integer) && code != USER_DEFINED && code.positive?
    end

    # [x of the left edge, cell width, y of the top edge, cell height].
    def grid
      if @tags[TRANSFORMATION]
        a, b, _, d, e, f, _, h = @tags[TRANSFORMATION]
        raise Unsupported, 'rotated grids are not supported' unless b.zero? && e.zero?

        corner_grid(d, a, h, -f)
      elsif @tags[TIEPOINT] && @tags[PIXEL_SCALE]
        i, j, _, x, y, = @tags[TIEPOINT]
        dx, dy, = @tags[PIXEL_SCALE]
        corner_grid(x - (i * dx), dx, y + (j * dy), dy)
      else
        raise Unsupported, 'the file does not say where its grid lies (no tiepoint and scale)'
      end
    end

    # Grids registered at cell centres (PixelIsPoint) are shifted half a
    # cell, so that x0, y0 is the top left corner of the first cell.
    def corner_grid(x0, dx, y0, dy)
      unless dx.positive? && dy.positive?
        raise Unsupported, 'grids flipped upside down or with no cell size are not supported'
      end
      return [x0, dx, y0, dy] unless @keys[RASTER_TYPE] == PIXEL_IS_POINT

      [x0 - (dx / 2), dx, y0 + (dy / 2), dy]
    end

    def parse_nodata(text)
      return if text.nil? || text.strip.empty?

      text.strip.casecmp('nan').zero? ? Float::NAN : Float(text.strip)
    rescue ArgumentError
      nil
    end

    # GDAL keeps a band's scale and offset in an XML tag, e.g.
    # <Item name="SCALE" sample="0" role="scale">0.1</Item>.
    def scale_and_offset(xml)
      return [1, 0] if xml.nil?

      [metadata_item(xml, 'scale') || 1, metadata_item(xml, 'offset') || 0]
    end

    # The first band's value of a GDAL metadata item, or nil.
    def metadata_item(xml, role)
      item = xml[/<Item[^>]*role="#{role}"[^>]*>[^<]+</i] or return
      sample = item[/sample="(\d+)"/, 1]
      return unless sample.nil? || sample == '0'

      Float(item[/>([^<]+)</, 1])
    end
  end
end
