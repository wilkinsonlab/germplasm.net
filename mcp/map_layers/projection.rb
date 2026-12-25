require_relative 'unsupported'

module MapLayers
  # A layer's coordinate system, read from its shapefile's .prj (WKT), and
  # how to put a point (longitude, latitude) into it.
  #
  # We project the POINTS into the layer's system, never the layer's
  # polygons: a few thousand points instead of millions of vertices, and the
  # publisher's outlines stay exactly as published.
  #
  # Two kinds are handled, which covers the layers registered so far:
  # - longitude/latitude (GADM, most GeoJSON): no conversion;
  # - Transverse Mercator, e.g. UTM (MITECO's layers: ETRS89 zone 30 for the
  #   Peninsula and the Balearics, WGS 84 zone 28 for the Canaries).
  # Anything else raises Unsupported, so the next distribution is tried.
  #
  # Datums: WGS 84 and ETRS89 are taken as the same. They differ by well
  # under a metre in Spain, much less than the error of a collecting site's
  # coordinates. Another datum (e.g. ED50, about 200 m away in Spain) is
  # refused rather than silently shifted. No pure-Ruby projection gem was
  # found (proj4rb and rgeo-proj4 need the native PROJ library), hence this.
  module Projection
    # Datum names in WKT that mean WGS 84 or ETRS89.
    DATUMS = %w[WGS_1984 WGS84 WGS_84 ETRS_1989 ETRS89 EUROPEAN_TERRESTRIAL_REFERENCE_SYSTEM_1989].freeze

    # Points further than this from a Transverse Mercator layer's central
    # meridian are not converted (the series is meant for a band around it);
    # such a point cannot be inside the layer anyway.
    MAX_DEGREES_FROM_MERIDIAN = 45

    # Longitude and latitude, in degrees: no conversion.
    module LonLat
      module_function

      def forward(lon, lat)
        [lon, lat]
      end

      def box(box)
        box
      end

      # Grid squares for indexing points (see PointIndex), in degrees.
      def square_size
        0.25
      end

      def name
        'longitude/latitude'
      end
    end

    # Transverse Mercator by the Krüger series to the sixth order in n, as
    # given by Karney (2011), "Transverse Mercator with an accuracy of a few
    # nanometers", J. Geodesy 85: 475-485, eqs. 7, 9, 10, 35 and 36.
    # Accurate to well under a millimetre within a few thousand km of the
    # central meridian, so also on MITECO's zone 30 stretched over the
    # Balearics (4.3 degrees east, 7 degrees from the meridian).
    class TransverseMercator
      attr_reader :name

      # @param semi_major [Float] the ellipsoid's semi-major axis, metres
      # @param flattening [Float] its flattening
      # @param scale [Float] scale factor on the central meridian (k0)
      # @param lon0 [Float] central meridian, degrees
      # @param lat0 [Float] latitude of origin, degrees
      # @param false_easting [Float], false_northing [Float] metres
      def initialize(semi_major:, flattening:, scale:, lon0:, lat0: 0.0, false_easting: 0.0, false_northing: 0.0,
                     name: nil)
        @lon0 = lon0
        @false_easting = false_easting
        @false_northing = false_northing
        @name = name || 'Transverse Mercator'
        @e = Math.sqrt(flattening * (2 - flattening))
        third = flattening / (2 - flattening) # Karney's n, the third flattening
        rectifying = (1 + ((third**2) / 4) + ((third**4) / 64) + ((third**6) / 256)) / (1 + third)
        @scaled_radius = scale * semi_major * rectifying # Karney's k0 A (eq. 14)
        @alpha = alphas(third)
        @northing_of_origin = lat0.zero? ? 0.0 : @scaled_radius * xi_eta(lat0, 0.0).first
      end

      # @return [Array(Float, Float), nil] [easting, northing] in metres;
      #   nil for a point too far from the central meridian
      def forward(lon, lat)
        dlon = ((lon - @lon0 + 540) % 360) - 180
        return if dlon.abs > MAX_DEGREES_FROM_MERIDIAN

        xi, eta = xi_eta(lat, dlon)
        [@false_easting + (@scaled_radius * eta), @false_northing + (@scaled_radius * xi) - @northing_of_origin]
      end

      # A box in longitude/latitude as a box in this system. Its edges are
      # curves here, so points along them are converted, not just corners.
      # @return [Array<Float>, nil] nil when no part of it can be converted
      def box(box)
        xys = edge_points(box).filter_map { |lon, lat| forward(lon, lat) }
        return if xys.empty?

        [xys.map(&:first).min, xys.map(&:last).min, xys.map(&:first).max, xys.map(&:last).max]
      end

      # Grid squares for indexing points, in metres.
      def square_size
        25_000.0
      end

      private

      # Nine points along each edge of a longitude/latitude box.
      def edge_points(box)
        min_lon, min_lat, max_lon, max_lat = box
        (0..8).flat_map do |i|
          lon = min_lon + ((max_lon - min_lon) * i / 8.0)
          lat = min_lat + ((max_lat - min_lat) * i / 8.0)
          [[lon, min_lat], [lon, max_lat], [min_lon, lat], [max_lon, lat]]
        end
      end

      # Karney's eq. 35: the coefficients of the series.
      def alphas(third)
        n2, n3, n4, n5, n6 = (2..6).map { |power| third**power }
        [
          (third / 2) - (2 * n2 / 3) + (5 * n3 / 16) + (41 * n4 / 180) - (127 * n5 / 288) + (7891 * n6 / 37_800),
          (13 * n2 / 48) - (3 * n3 / 5) + (557 * n4 / 1440) + (281 * n5 / 630) - (1_983_433 * n6 / 1_935_360),
          (61 * n3 / 240) - (103 * n4 / 140) + (15_061 * n5 / 26_880) + (167_603 * n6 / 181_440),
          (49_561 * n4 / 161_280) - (179 * n5 / 168) + (6_601_661 * n6 / 7_257_600),
          (34_729 * n5 / 80_640) - (3_418_889 * n6 / 1_995_840),
          212_378_941 * n6 / 319_334_400
        ]
      end

      # The point's position on the sphere of the conformal latitude
      # (xi', eta'), then the series (Karney's eqs. 7, 9, 10 and 36).
      def xi_eta(lat, dlon)
        phi = lat * Math::PI / 180
        lam = dlon * Math::PI / 180
        sin_phi = Math.sin(phi)
        tau_prime = Math.sinh(Math.atanh(sin_phi) - (@e * Math.atanh(@e * sin_phi)))
        xi_p = Math.atan2(tau_prime, Math.cos(lam))
        eta_p = Math.asinh(Math.sin(lam) / Math.sqrt((tau_prime**2) + (Math.cos(lam)**2)))
        xi = xi_p
        eta = eta_p
        @alpha.each_with_index do |alpha, j|
          k = 2 * (j + 1)
          xi += alpha * Math.sin(k * xi_p) * Math.cosh(k * eta_p)
          eta += alpha * Math.cos(k * xi_p) * Math.sinh(k * eta_p)
        end
        [xi, eta]
      end
    end

    # Ellipsoids by EPSG datum: [semi-major axis, inverse flattening].
    WGS84 = [6_378_137.0, 298.257223563].freeze
    GRS80 = [6_378_137.0, 298.257222101].freeze # ETRS89's

    module_function

    # A coordinate system named by its EPSG code, as GeoTIFF files and OGC
    # services name them: longitude/latitude on WGS 84 (4326) or ETRS89
    # (4258), or UTM on WGS 84 (326zz north, 327zz south) or ETRS89 (258zz).
    # @param code [Integer]
    # @return [LonLat, TransverseMercator]
    # @raise [Unsupported] for any other code
    def from_epsg(code)
      code = Integer(code)
      return LonLat if [4326, 4258].include?(code)

      zone, ellipsoid, south = utm_zone(code)
      raise Unsupported, "the coordinate system EPSG:#{code} is not supported yet" unless zone

      semi_major, inverse_flattening = ellipsoid
      TransverseMercator.new(semi_major: semi_major, flattening: 1 / inverse_flattening, scale: 0.9996,
                             lon0: (zone * 6) - 183.0, false_easting: 500_000.0,
                             false_northing: south ? 10_000_000.0 : 0.0, name: "EPSG:#{code}")
    end

    # [zone, ellipsoid, south?] for a UTM code, or nil.
    def utm_zone(code)
      case code
      when 32_601..32_660 then [code - 32_600, WGS84, false]
      when 32_701..32_760 then [code - 32_700, WGS84, true]
      when 25_828..25_838 then [code - 25_800, GRS80, false]
      end
    end

    # @param wkt [String] the contents of a .prj file (ESRI or OGC WKT 1)
    # @return [LonLat, TransverseMercator]
    # @raise [Unsupported] for any other system, datum or unit
    def from_wkt(wkt)
      wkt = wkt.to_s.strip
      raise Unsupported, 'the shapefile has no coordinate system (.prj is empty)' if wkt.empty?

      check_datum(wkt)
      return LonLat if wkt.match?(/\AGEOG(CS|CRS)\[/i)

      transverse_mercator(wkt)
    end

    def check_datum(wkt)
      datum = wkt[/DATUM\["([^"]+)"/i, 1].to_s
      return if DATUMS.any? { |name| datum.upcase.include?(name) }

      raise Unsupported, "coordinate systems on the datum #{datum.empty? ? '(none named)' : datum} are " \
                         'not supported yet (only WGS 84 and ETRS89)'
    end

    def transverse_mercator(wkt)
      projection = wkt[/PROJECTION\["([^"]+)"/i, 1].to_s
      unless projection.match?(/\Atransverse[_ ]mercator\z/i)
        raise Unsupported, "the #{projection.empty? ? 'unnamed' : projection} projection is not supported yet " \
                           '(only Transverse Mercator, e.g. UTM)'
      end

      semi_major, inverse_flattening = ellipsoid(wkt)
      check_metres(wkt)
      p = parameters(wkt)
      TransverseMercator.new(semi_major: semi_major, flattening: 1 / inverse_flattening,
                             scale: p.fetch('scale_factor', 1.0),
                             lon0: p.fetch('central_meridian', 0.0), lat0: p.fetch('latitude_of_origin', 0.0),
                             false_easting: p.fetch('false_easting', 0.0),
                             false_northing: p.fetch('false_northing', 0.0),
                             name: wkt[/\APROJCS\["([^"]+)"/i, 1])
    end

    # [semi-major axis, inverse flattening] from SPHEROID["name", a, 1/f].
    def ellipsoid(wkt)
      numbers = wkt.match(/SPHEROID\["[^"]*",\s*([-\d.eE+]+),\s*([-\d.eE+]+)/i)&.captures&.map(&:to_f)
      raise Unsupported, 'the coordinate system names no ellipsoid' unless numbers&.all?(&:positive?)

      numbers
    end

    # {"false_easting" => 500000.0, ...}
    def parameters(wkt)
      wkt.scan(/PARAMETER\["([^"]+)",\s*([-\d.eE+]+)\]/i).to_h { |key, value| [key.downcase, value.to_f] }
    end

    # The projected system's unit is the last UNIT in the WKT.
    def check_metres(wkt)
      factor = wkt.scan(/UNIT\["[^"]*",\s*([-\d.eE+]+)/i).last&.first.to_f
      return if (factor - 1.0).abs < 1e-9

      raise Unsupported, 'projected coordinates not in metres are not supported yet'
    end
  end
end
