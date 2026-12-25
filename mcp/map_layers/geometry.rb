module MapLayers
  # One unit of a map layer (a province, a vegetation series polygon, a
  # fire perimeter...): the attributes we kept and its outline.
  #
  # +rings+ holds every ring of the unit (outer boundaries, holes and the
  # rings of other parts, e.g. islands) as flat arrays of coordinates,
  # [x0, y0, x1, y1, ...], in the layer's own coordinate system. Flat Float
  # arrays are the most compact form Ruby offers (8 bytes a number), which
  # matters for big layers on a small server.
  # +bbox+ is [min_x, min_y, max_x, max_y], to rule points out cheaply.
  Feature = Struct.new(:properties, :rings, :bbox)

  # Point-in-polygon, written out by hand (no GIS library in the image).
  module Geometry
    module_function

    # Is the point (x, y) inside the feature?
    #
    # The even-odd rule: cast a ray from the point to the right and count
    # the edges it crosses, over ALL the feature's rings together. Odd means
    # inside. A point in a hole crosses the outer ring and the hole (even:
    # outside); a point on an island crosses only the island's ring (odd:
    # inside). So we never need to know which ring is a hole, which matters
    # because shapefiles mark holes only by ring direction, and GeoJSON and
    # shapefiles use opposite directions.
    #
    # Points exactly on an edge may fall either way; real collecting
    # coordinates are almost never exactly on a boundary.
    def contains?(feature, x, y)
      return false unless in_bbox?(feature.bbox, x, y)

      feature.rings.count { |ring| crosses?(ring, x, y) }.odd?
    end

    # Does a ray from (x, y) to the right cross this ring an odd number of
    # times? (Ring closed or not: a closing edge of zero length crosses
    # nothing.)
    def crosses?(ring, x, y)
      inside = false
      j = ring.size - 2
      i = 0
      while i < ring.size
        xi = ring[i]
        yi = ring[i + 1]
        xj = ring[j]
        yj = ring[j + 1]
        # The edge (i, j) straddles the ray's height, and meets it to the
        # right of the point.
        inside = !inside if (yi > y) != (yj > y) && x < ((xj - xi) * (y - yi) / (yj - yi)) + xi
        j = i
        i += 2
      end
      inside
    end

    def in_bbox?(bbox, x, y)
      x.between?(bbox[0], bbox[2]) && y.between?(bbox[1], bbox[3])
    end

    # @param rings [Array<Array<Float>>] flat rings
    # @return [Array<Float>] [min_x, min_y, max_x, max_y]
    def bbox_of(rings)
      xs = []
      ys = []
      rings.each do |ring|
        ring.each_slice(2) do |x, y|
          xs << x
          ys << y
        end
      end
      [xs.min, ys.min, xs.max, ys.max]
    end

    # The bounding box of a WKT geometry ("POLYGON((x y, x y, ...))"):
    # every coordinate pair, min and max. Longitude first (WKT's CRS84
    # order, as GeoDCAT-AP uses).
    # @return [Array<Float>, nil] [min_lon, min_lat, max_lon, max_lat]
    def wkt_bbox(wkt)
      numbers = wkt.to_s.sub(/\A\s*<[^>]*>\s*/, '').scan(/-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?/).map(&:to_f)
      return if numbers.size < 4 || numbers.size.odd?

      xs = numbers.each_slice(2).map(&:first)
      ys = numbers.each_slice(2).map(&:last)
      [xs.min, ys.min, xs.max, ys.max]
    end

    # Do two bounding boxes overlap (touching counts)?
    def overlap?(a, b)
      a[0] <= b[2] && b[0] <= a[2] && a[1] <= b[3] && b[1] <= a[3]
    end
  end

  # A unit's edges sorted into horizontal strips, so that many points can be
  # tested against a detailed outline quickly.
  #
  # Geometry.contains? follows every edge of every ring for each point. A
  # vegetation series outline can have 50,000 edges and thousands of points
  # inside its box: hundreds of millions of tests. A ray cast to the right
  # from a point can only cross edges that span the point's height, so here
  # each edge is filed under the strips its height range touches, once per
  # unit, and a point is tested against the edges of its own strip only:
  # usually a few dozen. Same even-odd rule, same answer (the crossings of
  # all rings counted together: odd is inside).
  class EdgeStrips
    # About this many edges a strip; at most MAX_STRIPS strips.
    EDGES_A_STRIP = 8
    MAX_STRIPS = 4096

    def initialize(feature)
      @bbox = feature.bbox
      edges = feature.rings.sum { |ring| ring.size / 2 }
      @count = (edges / EDGES_A_STRIP).clamp(1, MAX_STRIPS)
      height = @bbox[3] - @bbox[1]
      @height = height.positive? ? height / @count : 1.0
      @strips = Array.new(@count) { [] }
      feature.rings.each { |ring| file_edges(ring) }
    end

    def contains?(x, y)
      return false unless Geometry.in_bbox?(@bbox, x, y)

      edges = @strips[strip(y)]
      inside = false
      k = 0
      while k < edges.size
        x1 = edges[k]
        y1 = edges[k + 1]
        x2 = edges[k + 2]
        y2 = edges[k + 3]
        inside = !inside if (y1 > y) != (y2 > y) && x < ((x2 - x1) * (y - y1) / (y2 - y1)) + x1
        k += 4
      end
      inside
    end

    private

    # Files each edge of the ring (closing edge included) under every strip
    # its height range touches. Flat edges never cross a horizontal ray.
    def file_edges(ring)
      j = ring.size - 2
      i = 0
      while i < ring.size
        y1 = ring[j + 1]
        y2 = ring[i + 1]
        unless y1 == y2
          low, high = y1 < y2 ? [y1, y2] : [y2, y1]
          (strip(low)..strip(high)).each { |s| @strips[s].push(ring[j], y1, ring[i], y2) }
        end
        j = i
        i += 2
      end
    end

    def strip(y)
      ((y - @bbox[1]) / @height).floor.clamp(0, @count - 1)
    end
  end
end
