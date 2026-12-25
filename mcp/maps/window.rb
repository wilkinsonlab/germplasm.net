module Maps
  # The part of a longitude/latitude grid (an ELC map) that a map page draws,
  # and the size of its picture.
  #
  # Web maps use the Web Mercator projection, where a degree of latitude
  # grows taller away from the equator. A grid in degrees laid straight over
  # such a map would be misplaced by several cells in the middle of Spain, so
  # the picture is made in Mercator rows (UnitImage) and only stretched
  # linearly, as web maps stretch pictures.
  class Window
    # [west, south, east, north] of the whole grid, its cell size in degrees, columns and rows.
    Grid = Struct.new(:west, :south, :east, :north, :cell, :width, :height, keyword_init: true)

    # Around the points: their box widened by a fifth of its size, and by
    # at least MARGIN degrees, so the units next to the points show too.
    MARGIN = 0.25
    # The picture's longest side, in pixels; a small window is drawn with
    # up to SCALE pixels per cell, so the cells' edges stay sharp.
    MAX_SIDE = 2400
    SCALE = 3

    attr_reader :grid, :first_col, :last_col, :first_row, :last_row

    # The grid of a saved elc_map answer, nil if it says none.
    def self.grid_of(answer)
      g = answer.is_a?(Hash) ? answer.dig('summary', 'grid') : nil
      return unless complete?(g)

      west, south, east, north = g['bbox'].map(&:to_f)
      width = g['width'].to_i
      Grid.new(west: west, south: south, east: east, north: north, width: width, height: g['height'].to_i,
               cell: (g['cell_degrees'] || ((east - west) / width)).to_f)
    end

    def self.complete?(grid)
      grid.is_a?(Hash) && grid['bbox'].is_a?(Array) && grid['width'] && grid['height']
    end

    # @param lon_lat [Array<Array(Float, Float)>] the points; none = the whole grid
    def self.around(grid, lon_lat)
      return new(grid, 0, grid.width - 1, 0, grid.height - 1) if lon_lat.empty?

      west, east = widened(lon_lat.map(&:first))
      south, north = widened(lon_lat.map(&:last))
      cols = [west, east].map { |x| ((x - grid.west) / grid.cell).floor.clamp(0, grid.width - 1) }
      rows = [north, south].map { |y| ((grid.north - y) / grid.cell).floor.clamp(0, grid.height - 1) }
      new(grid, *cols, *rows)
    end

    # [min, max] of the values, widened by a fifth of their spread or MARGIN.
    def self.widened(values)
      pad = [(values.max - values.min) / 5, MARGIN].max
      [values.min - pad, values.max + pad]
    end

    def initialize(grid, first_col, last_col, first_row, last_row)
      @grid = grid
      @first_col = first_col
      @last_col = [last_col, first_col].max
      @first_row = first_row
      @last_row = [last_row, first_row].max
    end

    def west = grid.west + (first_col * grid.cell)
    def east = grid.west + ((last_col + 1) * grid.cell)
    def north = grid.north - (first_row * grid.cell)
    def south = grid.north - ((last_row + 1) * grid.cell)
    def columns = last_col - first_col + 1

    # [[south, west], [north, east]], as Leaflet takes a picture's corners.
    def leaflet_bounds
      [[south.round(8), west.round(8)], [north.round(8), east.round(8)]]
    end

    # Pixels per grid column.
    def scale
      @scale ||= (MAX_SIDE / columns).clamp(1, SCALE)
    end

    def image_width
      columns * scale
    end

    # As many Mercator rows as keep the pixels square, at most MAX_SIDE.
    def image_height
      @image_height ||= ((Window.mercator(north) - Window.mercator(south)) / pixel_height).ceil.clamp(1, MAX_SIDE)
    end

    # A pixel's width in Mercator units (radians of longitude).
    def pixel_height
      grid.cell * Math::PI / 180 / scale
    end

    # The grid row (of the whole grid) under each picture row, from the top.
    # @return [Array<Integer>]
    def source_rows
      top = Window.mercator(north)
      step = (top - Window.mercator(south)) / image_height
      Array.new(image_height) do |j|
        latitude = Window.latitude(top - ((j + 0.5) * step))
        ((grid.north - latitude) / grid.cell).floor.clamp(first_row, last_row)
      end
    end

    # Web Mercator's y (in radians) of a latitude, and back.
    def self.mercator(latitude)
      Math.log(Math.tan((Math::PI / 4) + (latitude * Math::PI / 360)))
    end

    def self.latitude(y)
      Math.atan(Math.sinh(y)) * 180 / Math::PI
    end
  end
end
