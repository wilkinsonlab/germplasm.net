require_relative 'geometry'

module MapLayers
  # Finds which points lie inside a unit, quickly, so that a layer's units
  # can be tested one at a time as they are read and then let go.
  #
  # Once per layer, the points are put in the layer's coordinate system and
  # sorted into a grid of squares (0.25 degrees, or 25 km for a layer in
  # metres). For a unit we look only at the squares its bounding box covers,
  # and test the points there against its outline:
  #
  #   +-----+-----+-----+
  #   |  .  |  .  |     |   a unit whose box covers the two right-hand
  #   +-----+-----+-----+   columns is tested against the points in those
  #   |     | .:  |  .  |   squares only
  #   +-----+-----+-----+
  #
  # Indexing the points, not the units, means a layer never has to be held
  # in memory whole: a 193 MB shapefile is read polygon by polygon. (Until
  # 0.3.1, Locator indexed the units instead.)
  class PointIndex
    # @param points [Array<#longitude, #latitude>]
    # @param projection [#forward, #square_size] the layer's coordinate system
    def initialize(points, projection)
      @square_size = projection.square_size.to_f
      @xys = points.map { |point| projection.forward(point.longitude, point.latitude) }
      @by_square = Hash.new { |hash, square| hash[square] = [] }
      @xys.each_with_index { |xy, i| @by_square[square(*xy)] << i if xy }
    end

    # @param feature [Feature] a unit, in the layer's coordinates
    # @return [Array<Integer>] the positions (in the list given) of the
    #   points inside it
    def inside(feature)
      candidates = candidates(feature.bbox)
      tester = strips?(feature, candidates) ? EdgeStrips.new(feature) : nil
      candidates.select do |i|
        x, y = @xys[i]
        tester ? tester.contains?(x, y) : Geometry.contains?(feature, x, y)
      end
    end

    private

    # Worth filing the unit's edges into strips first? Yes when testing
    # every edge for every candidate would cost much more than filing them.
    def strips?(feature, candidates)
      candidates.size > 4 && feature.rings.sum(&:size) > 64
    end

    def square(x, y)
      [(x / @square_size).floor, (y / @square_size).floor]
    end

    # The points in the squares the box covers. When the box covers more
    # squares than there are squares with points (a unit as large as the
    # country), the occupied squares are checked instead.
    def candidates(bbox)
      first_column, first_row = square(bbox[0], bbox[1])
      last_column, last_row = square(bbox[2], bbox[3])
      columns = first_column..last_column
      rows = first_row..last_row
      if columns.size * rows.size > @by_square.size
        return @by_square.select { |(column, row), _| columns.cover?(column) && rows.cover?(row) }.values.flatten
      end

      columns.flat_map { |column| rows.flat_map { |row| @by_square.fetch([column, row], []) } }
    end
  end
end
