module Elc
  # The grid an ELC map is made on: longitude/latitude (EPSG:4326) cells of
  # a whole number of arc-seconds, lined up with CHELSA V2.1's 30-arc-second
  # grid, so that at 30" every cell is exactly one CHELSA cell. Every other
  # layer is read at the cells' centres.
  #
  # Cells are numbered row by row from the top left: index = row * width + col.
  class Grid
    # The top left corner of CHELSA V2.1's global grid (its cells' edges).
    ORIGIN = [-180.0001388888889, 84.0001388888889].freeze
    RESOLUTIONS = [30, 150, 300, 600].freeze # arc-seconds: about 1, 5, 10 and 20 km, as CAPFITOGEN offers

    attr_reader :x0, :y0, :cell, :width, :height, :arcsec

    # The smallest such grid that covers a box.
    # @param bbox [Array<Float>] [min_lon, min_lat, max_lon, max_lat]
    def self.covering(bbox, arcsec: 30)
      unless RESOLUTIONS.include?(arcsec)
        raise ArgumentError,
              "resolution must be one of #{RESOLUTIONS.join(', ')} arc-seconds"
      end

      cell = arcsec / 3600.0
      c0 = ((bbox[0] - ORIGIN[0]) / cell).floor
      c1 = ((bbox[2] - ORIGIN[0]) / cell).ceil
      r0 = ((ORIGIN[1] - bbox[3]) / cell).floor
      r1 = ((ORIGIN[1] - bbox[1]) / cell).ceil
      new(ORIGIN[0] + (c0 * cell), ORIGIN[1] - (r0 * cell), arcsec, c1 - c0, r1 - r0)
    end

    def initialize(x0, y0, arcsec, width, height)
      @x0 = x0
      @y0 = y0
      @arcsec = arcsec
      @cell = arcsec / 3600.0
      @width = width
      @height = height
    end

    def size = width * height

    # [min_lon, min_lat, max_lon, max_lat] of the cells' outer edges.
    def bbox
      [x0, y0 - (height * cell), x0 + (width * cell), y0]
    end

    # Longitude of a column's centres; latitude of a row's.
    def lon(col) = x0 + ((col + 0.5) * cell)
    def lat(row) = y0 - ((row + 0.5) * cell)

    def to_h
      { 'crs' => 'EPSG:4326', 'resolution_arcsec' => arcsec, 'cell_degrees' => cell, 'width' => width,
        'height' => height, 'bbox' => bbox.map { |v| v.round(8) } }
    end
  end
end
