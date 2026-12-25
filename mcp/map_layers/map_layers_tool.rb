require_relative '../core/tool'
require_relative 'catalog'

module MapLayers
  module Tools
    # Lists the registered map layers (DCAT records in the Germplasm.NET FDP
    # Index), so an agent can choose one for assign_units.
    class ListLayers < Mcp::Tool
      tool_name 'map_layers'
      title 'Maps to place points in'
      summary 'Lists the maps (layers) that points can be placed in, e.g. provinces, protected sites or ' \
              'vegetation series. Use it before assign_units.'

      description <<~TEXT
        Each layer is a map of areas (units: provinces, municipalities, Natura 2000 sites, vegetation series, provenance regions...) or of values (e.g. rainfall), described in the Germplasm.NET FDP Index and read from its publisher's own files when used. New maps appear here when they are registered; do not assume a map exists until this tool lists it.

        Give bounding_box to list only the maps that cover your points' area, and words or theme to narrow further. With no parameters, every registered map is listed.

        Each layer gives: layer (its identifier: pass it to assign_units exactly as given), title, unit_kind (what one unit is), publisher, license (tell the user, and acknowledge the publisher when results are used), covers (the area it covers: [west, south, east, north]), formats (the kinds of source it is published as), gives ("units": each point gets the units it is in; "a value per point": each point gets a number, e.g. rainfall in mm), usable (false: assign_units cannot read this layer yet, and not_usable_because says why; do not plan a step with it, and tell the user it is listed but not usable yet). Usable layers come first.
      TEXT

      param :bounding_box, type: 'array', items: { type: 'number' }, minItems: 4, maxItems: 4,
                           description: 'The area of your points: [west, south, east, north] in decimal degrees, ' \
                                        'e.g. [-4.0, 40.0, -3.5, 40.6]. Only maps covering it are listed.'
      param :words, type: 'string',
                    description: 'Words that must all appear in the title, description or unit kind, ' \
                                 'e.g. "vegetation" or "province".'
      param :theme, type: 'string',
                    description: 'An INSPIRE theme code, e.g. "au" (administrative units), "ps" (protected ' \
                                 'sites), "br" (bio-geographical regions), "mf" (meteorological features).'

      example 'Province maps around Madrid', bounding_box: [-4.0, 40.0, -3.5, 40.6], theme: 'au', words: 'province'

      def self.run(args)
        layers = Catalog.layers(covering: box(args['bounding_box']), text: args['words'], theme: args['theme'])
        layers = layers.partition(&:usable?).flatten # usable first, each group still by title
        { 'count' => layers.size, 'usable' => layers.count(&:usable?), 'layers' => layers.map(&:summary) }
      rescue Http::Error => e
        raise Mcp::SourceError, "The Germplasm.NET FDP Index, which lists the maps, failed (#{e.message}). " \
                                'Try again later.'
      end

      # The bounding box as four floats, nil when not given.
      def self.box(value)
        return if value.nil?
        return value.map(&:to_f) if value.is_a?(Array) && value.size == 4 && value.all?(Numeric)

        raise Mcp::ToolError, 'bounding_box must be four numbers: [west, south, east, north].'
      end
    end
  end
end
