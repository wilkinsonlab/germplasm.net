require 'uri'
require_relative 'fetcher'
require_relative 'geojson'

module MapLayers
  # Asks an OGC Web Feature Service (WFS) for the units of one feature type
  # inside a bounding box, as GeoJSON. Only the area around the points is
  # fetched, however big the layer is.
  #
  # Axis order is the classic WFS trap: in WFS 1.1 and 2.0, "EPSG:4326"
  # officially means latitude first, and servers differ in whether they
  # follow that. So we ask in WFS 1.0.0, where coordinates are always
  # longitude, latitude; and we check the answer: if the units lie near the
  # box only with x and y swapped, we swap them back and say so.
  module Wfs
    MAX_FEATURES = 5_000

    module_function

    # @param distribution [Distribution] kind :wfs, with a feature type
    # @param within [Array<Float>] [min_lon, min_lat, max_lon, max_lat]
    # @return [Array(Array<Feature>, Fetcher::Download, Array<String>)] the
    #   units, the request as fetched (for provenance), and notes
    def features(distribution, within, now: Time.now)
      unless distribution.feature_type
        raise ArgumentError, 'the WFS distribution names no feature type (gnl:featureType)'
      end

      download = Fetcher.fetch(request_url(distribution, within), now: now)
      selection = distribution.selection
      features = GeoJson.features(File.read(download.path), selection)
      notes = []
      features, swapped = unswap(features, within)
      notes << 'The WFS answered latitude first; its coordinates were swapped back.' if swapped
      if features.size >= MAX_FEATURES
        notes << "The WFS returned its maximum of #{MAX_FEATURES} units; some may be missing."
      end
      [features, download, notes]
    end

    # The GetFeature request for the units in +within+.
    def request_url(distribution, within)
      query = URI.encode_www_form(
        service: 'WFS', version: '1.0.0', request: 'GetFeature', typeName: distribution.feature_type,
        outputFormat: 'application/json', srsName: 'EPSG:4326', maxFeatures: MAX_FEATURES,
        bbox: within.map { |n| n.round(6) }.join(',')
      )
      base = distribution.url.to_s.split('?').first
      "#{base}?#{query}"
    end

    # If no unit lies near the box but some do once x and y are swapped,
    # the server answered latitude first: swap every coordinate back.
    def unswap(features, within)
      return [features, false] if features.empty? || any_near?(features, within)

      flipped = features.map { |f| swap_axes(f) }
      any_near?(flipped, within) ? [flipped, true] : [features, false]
    end

    def any_near?(features, within)
      features.any? { |f| Geometry.overlap?(f.bbox, within) }
    end

    def swap_axes(feature)
      rings = feature.rings.map { |ring| ring.each_slice(2).flat_map { |x, y| [y, x] } }
      Feature.new(feature.properties, rings, Geometry.bbox_of(rings))
    end
  end
end
