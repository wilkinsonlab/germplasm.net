require_relative 'geometry'

module MapLayers
  # Finds which units of a layer contain a point, quickly.
  #
  # Testing a point against every unit of a big layer (8,000 municipalities)
  # would be slow. So, once per layer, we lay a grid of squares over the map
  # (0.25 degrees a side by default) and note, for each square, which units
  # might be in it: every unit whose bounding box overlaps that square.
  # To place a point we work out its square and test only the units noted
  # there, usually a handful.
  #
  #   +-----+-----+-----+
  #   |     | A   | A,B |   a point in the top-right square is tested
  #   +-----+-----+-----+   against A and B only
  #   |     | A   | B   |
  #   +-----+-----+-----+
  #
  # A unit so large that its box covers more than MAX_SQUARES squares (a
  # whole country in a fine grid) is not noted square by square; it goes in
  # a short list of units that every point is tested against.
  class Locator
    MAX_SQUARES = 2_500

    # @param features [Array<Feature>] the layer's units
    # @param square_size [Float] the side of a grid square, in the layer's
    #   coordinate units: 0.25 degrees; pass e.g. 25_000 for a layer in metres
    def initialize(features, square_size: 0.25)
      @square_size = square_size.to_f
      @features_by_square = Hash.new { |hash, square| hash[square] = [] }
      @features_everywhere = []
      features.each { |feature| add_to_grid(feature) }
    end

    # @return [Array<Feature>] every unit containing the point (x, y), in
    #   layer order. More than one when units overlap, as Natura 2000 sites
    #   do; none when the point is outside them all.
    def features_at(x, y)
      candidates = @features_by_square.fetch(grid_square(x, y), []) + @features_everywhere
      candidates.select { |feature| Geometry.contains?(feature, x, y) }
    end

    private

    # The grid square a point is in, as [column, row].
    def grid_square(x, y)
      [(x / @square_size).floor, (y / @square_size).floor]
    end

    # Notes the unit in every square its bounding box overlaps.
    def add_to_grid(feature)
      min_x, min_y, max_x, max_y = feature.bbox
      first_column, first_row = grid_square(min_x, min_y)
      last_column, last_row = grid_square(max_x, max_y)
      squares = (last_column - first_column + 1) * (last_row - first_row + 1)
      return @features_everywhere << feature if squares > MAX_SQUARES

      (first_column..last_column).each do |column|
        (first_row..last_row).each { |row| @features_by_square[[column, row]] << feature }
      end
    end
  end
end
