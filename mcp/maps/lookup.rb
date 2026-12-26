require_relative 'link'

module Maps
  # GET /mcp/maps?key=<key>: the address of a saved result's map page, as
  # JSON. The map page is the published function (its DCAT record, of type
  # flair:Map_page, is in Germplasm-NET/germplasm-net-tools), and this is its
  # endpoint: the FLAIR-GG Virtual Platform calls a service server-side, with
  # query parameters, and shows what comes back, so neither the page's own
  # address (the key is in the path) nor a POST would reach a VP user
  # (decided with Mark, 2026-12-26). The answer is small: what the result
  # is, and where to see it; the page itself loads the rest.
  module Lookup
    UUID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/
    EXAMPLE_KEY = 'fc21d155-3149-4764-b191-4fde8a6dca3c'.freeze # Papaver rhoeas by province, 2026-12-26
    NO_KEY = 'Give key: the key of a saved result of unit_coverage, assign_units or elc_map (files.key in the ' \
             "tool's answer), e.g. key=#{EXAMPLE_KEY}.".freeze

    module_function

    # The key from the query, or nil when it is missing or not a key.
    def key_from(params)
      key = params['key'].to_s.strip.downcase
      key.match?(UUID) ? key : nil
    end

    # +data+ is the page's data (MapData.build); +base+ the server's public address.
    def answer(key, data, base)
      page = "#{base}#{PATH}#{key}"
      answer = { 'key' => key, 'map_page' => page, 'title' => data['title'], 'kind' => data['kind'],
                 'map' => data.dig('layer', 'title'), 'data' => "#{page}/data.json" }
      if data['points'].to_h.values.any? { |points| Array(points).any? }
        answer['field_waypoints'] = { 'gpx' => "#{page}/field.gpx", 'kml' => "#{page}/field.kml" }
      end
      answer
    end
  end
end
