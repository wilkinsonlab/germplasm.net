require_relative '../core/ldp_store'
require_relative '../core/saved_result'
require_relative '../map_layers/layer'
require_relative 'variables'

module Elc
  # An ELC map that elc_map saved, as a map layer that assign_units can use:
  # each point's unit is its ELC category. The map is the saved GeoTIFF
  # (<key>.tif); its record is the saved answer (<key>.json).
  module SavedMap
    IANA_TIFF = 'https://www.iana.org/assignments/media-types/image/tiff'.freeze

    module_function

    # Is this a key (as elc_map gives it) rather than a layer IRI?
    def key?(text)
      text.to_s.strip.match?(Mcp::SavedResult::KEY)
    end

    # @return [MapLayers::Layer]
    # @raise [Mcp::ToolError] if the key holds no ELC map; [Mcp::SourceError] if the store is down
    def layer(key)
      key = key.to_s.strip
      answer = load(key)
      area = answer.dig('summary', 'area') || {}
      MapLayers::Layer.new(
        iri: LdpStore.url_for("#{key}.json"), title: "ELC map of #{area['title'] || 'an area'} (#{key})",
        description: 'Ecogeographic land characterization map made by elc_map', unit_kind: 'ELC category',
        themes: [], license: nil, publisher: nil, publisher_name: 'Germplasm.NET elc_map (from the sources it lists)',
        source: LdpStore.url_for("#{key}.trig"), landing_page: nil, bbox: answer.dig('summary', 'grid', 'bbox'),
        distributions: [distribution(key, answer)], parts: [], alternatives: [], cell_value: :category
      )
    end

    def load(key)
      raise Mcp::ToolError, 'This server keeps no files, so an ELC map key cannot be used here.' \
        unless LdpStore.configured?

      answer = LdpStore.get_json("#{key}.json")
      return answer if answer.is_a?(Hash) && answer['kind'] == 'elc_map'

      raise Mcp::ToolError, "The key #{key} is not an ELC map. As layer, give a layer identifier from " \
                            'map_layers, or the key elc_map gave.'
    rescue Http::Error => e
      raise Mcp::ToolError, "Nothing is saved under the key #{key}. Use a key exactly as elc_map gave it." \
        if e.status == 404

      raise Mcp::SourceError, "The store of saved results did not answer (#{e.message}). Try again later."
    end

    # The saved GeoTIFF, with each category's clusters as its label.
    def distribution(key, answer)
      MapLayers::Distribution.new(
        iri: LdpStore.url_for("#{key}.tif"), title: 'the ELC map (GeoTIFF)',
        download_url: LdpStore.url_for("#{key}.tif"),
        media_type: IANA_TIFF, crs: 'http://www.opengis.net/def/crs/EPSG/0/4326', packaged_files: [],
        filter_values: [], no_data: 0.0, unit_labels: labels(answer)
      )
    end

    # {"12" => "climate 1, terrain 2, soil 3"}
    def labels(answer)
      Array(answer['legend']).to_h do |row|
        [row['category'].to_s, Variables::COMPONENTS.map { |c| "#{c} #{row[c]}" }.join(', ')]
      end
    end
  end
end
