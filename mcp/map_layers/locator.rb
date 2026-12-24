require_relative 'geometry'

module MapLayers
  # Finds which features of a layer contain a point, quickly.
  #
  # Each feature is filed under every square of a coarse grid that its
  # bounding box touches. For a point we then test only the features filed
  # in the point's square, not the whole layer: a province-sized feature
  # sits in a few dozen squares, so a lookup in a layer of 8,000
  # municipalities tests a handful of polygons.
  #
  # Features too big to file cheaply (more than MAX_CELLS squares, e.g. a
  # whole-country polygon in a fine grid) go in a short list that every
  # lookup checks.
  class Locator
    MAX_CELLS = 2_500

    # @param features [Array<Feature>]
    # @param cell [Float] grid square size, in the layer's coordinate units
    #   (0.25 degrees; pass e.g. 25_000 for a layer in metres)
    def initialize(features, cell: 0.25)
      @cell = cell.to_f
      @grid = Hash.new { |hash, key| hash[key] = [] }
      @big = []
      features.each { |feature| file(feature) }
    end

    # @return [Array<Feature>] every feature containing (x, y), in layer
    #   order (more than one when the layer's features overlap, as
    #   Natura 2000 sites do)
    def features_at(x, y)
      candidates = @grid.fetch(key(x, y), []) + @big
      candidates.select { |feature| Geometry.contains?(feature, x, y) }.uniq
    end

    private

    def key(x, y)
      [(x / @cell).floor, (y / @cell).floor]
    end

    def file(feature)
      min_x, min_y, max_x, max_y = feature.bbox
      first = key(min_x, min_y)
      last = key(max_x, max_y)
      if (last[0] - first[0] + 1) * (last[1] - first[1] + 1) > MAX_CELLS
        @big << feature
        return
      end

      (first[0]..last[0]).each do |i|
        (first[1]..last[1]).each { |j| @grid[[i, j]] << feature }
      end
    end
  end
end
