require 'json'
require_relative 'geometry'
require_relative 'selection'

module MapLayers
  # Reads a GeoJSON document (RFC 7946: a FeatureCollection, a Feature or a
  # bare geometry) into Features. Polygons and MultiPolygons only: points
  # and lines have no inside. Coordinates are [longitude, latitude] in
  # WGS 84, as the RFC says, unless the publisher says otherwise.
  #
  # The whole document is parsed at once, so this suits small and
  # medium-sized files (GADM's, or a WFS answer for the points' area). Big
  # downloads are better read as shapefiles, record by record.
  module GeoJson
    module_function

    # @param text [String] the GeoJSON document
    # @param selection [Selection]
    # @return [Array<Feature>]
    def features(text, selection)
      doc = JSON.parse(text)
      list = case doc['type']
             when 'FeatureCollection' then Array(doc['features'])
             when 'Feature' then [doc]
             else [{ 'type' => 'Feature', 'properties' => {}, 'geometry' => doc }]
             end
      list.filter_map { |item| feature(item, selection) }
    rescue JSON::ParserError => e
      raise ArgumentError, "not GeoJSON (#{e.message[0, 80]})"
    end

    def feature(item, selection)
      properties = item['properties'] || {}
      return unless selection.wanted?(properties)

      rings = rings_of(item['geometry'])
      return if rings.empty?

      bbox = Geometry.bbox_of(rings)
      return unless selection.near?(bbox)

      Feature.new(selection.kept(properties), rings, bbox)
    end

    # Every ring of a geometry, flattened to [x0, y0, x1, y1, ...].
    def rings_of(geometry)
      return [] unless geometry.is_a?(Hash)

      case geometry['type']
      when 'Polygon' then flat(geometry['coordinates'])
      # A MultiPolygon is a list of Polygons: one level more to flatten.
      when 'MultiPolygon' then flat(geometry['coordinates'].flatten(1))
      when 'GeometryCollection' then geometry['geometries'].flat_map { |part| rings_of(part) }
      else []
      end
    end

    # [[[x, y], [x, y], ...], ...] -> [[x, y, x, y, ...], ...]
    def flat(rings)
      rings.map { |ring| ring.flat_map { |position| [position[0].to_f, position[1].to_f] } }
    end
  end
end
