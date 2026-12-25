require 'csv'
require_relative '../core/saved_result'

module MapLayers
  # A set of points saved by another tool, read by its key, so that tools
  # pass points to each other on the server instead of through the model
  # (which would cost tokens, and lose rows when an answer was shortened).
  #
  # Any saved CSV with coordinates will do:
  # - occurrence_points: id, latitude, longitude, ...
  # - species_location: bank, scientific_name, accession_number, latitude
  #   and longitude as the bank wrote them, and decimal_latitude,
  #   decimal_longitude (converted: these are the ones used).
  module PointSet
    MAX_POINTS = 50_000
    LATITUDE = %w[decimal_latitude latitude].freeze
    LONGITUDE = %w[decimal_longitude longitude].freeze
    ID = %w[id accession_number].freeze

    # @return [Hash] {points: [{'id', 'latitude', 'longitude'}], url:,
    #   key:, without_coordinates:, source_tool:}
    # @raise [Mcp::ToolError]
    def self.load(key)
      answer, text = Mcp::SavedResult.load(key, 'points_key')
      table = CSV.parse(text, headers: true)
      lat = column(table, LATITUDE)
      lon = column(table, LONGITUDE)
      unless lat && lon
        raise Mcp::ToolError, "The file saved under #{key} has no coordinates. Give the key of " \
                              'occurrence_points or species_location.'
      end

      points(table, lat, lon).merge(key: key.strip, url: LdpStore.url_for("#{key.strip}.csv"),
                                    source_tool: tool_of(answer))
    end

    # The first of +names+ that the table has.
    def self.column(table, names)
      names.find { |name| table.headers.include?(name) }
    end

    # The rows with usable decimal coordinates, each point once.
    def self.points(table, lat, lon)
      id = column(table, ID)
      points = []
      skipped = 0
      table.each_with_index do |row, i|
        la, lo = coordinates(row[lat], row[lon])
        next skipped += 1 unless la

        points << { 'id' => (id && row[id]) || (i + 1).to_s, 'latitude' => la, 'longitude' => lo }
      end
      points.uniq!
      if points.size > MAX_POINTS
        raise Mcp::ToolError, "The saved set has #{points.size} points; at most #{MAX_POINTS} can be placed in one " \
                              'call. Ask occurrence_points for a smaller area.'
      end

      { points: points, without_coordinates: skipped }
    end

    # [latitude, longitude] as numbers in range, or nil.
    def self.coordinates(lat, lon)
      la = Float(lat, exception: false)
      lo = Float(lon, exception: false)
      [la, lo] if la&.between?(-90, 90) && lo&.between?(-180, 180)
    end

    # Which tool made the saved answer, when it says.
    def self.tool_of(answer)
      return 'species_location' if answer.is_a?(Hash) && answer.key?('species_name') && answer.key?('banks')
      return 'occurrence_points' if answer.is_a?(Hash) && answer.dig('summary', 'gbif_records')

      nil
    end
  end
end
