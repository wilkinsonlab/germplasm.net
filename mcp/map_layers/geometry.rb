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
end
