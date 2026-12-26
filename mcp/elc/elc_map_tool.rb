require_relative '../core/tool'
require_relative '../map_layers/catalog'
require_relative 'area'
require_relative 'grid'
require_relative 'jobs'
require_relative 'map_maker'
require_relative 'publication'
require_relative 'variables'
require_relative '../maps/link'

module Elc
  module Tools
    # Makes an ELC map: the ecogeographic units for a gap analysis of the
    # environments a species grows in, rather than its administrative areas.
    class ElcMap < Mcp::Tool
      tool_name 'elc_map'
      title 'Ecogeographic land characterization (ELC) map'
      summary 'Makes an ecogeographic land characterization (ELC) map of an area from climate, soil and terrain ' \
              'maps, as CAPFITOGEN does.'

      description <<~TEXT
        An ELC map divides an area into categories of similar environment: its cells are clustered on climate, on terrain and on soil, and each cell's category is its combination of the three clusters (CAPFITOGEN3's ELCmapas, default method; Parra-Quijano et al. 2012). Use it for an ecogeographic gap analysis: give the answer's files.key as the layer of assign_units, for the wild occurrences and for the accessions, then compare the two with unit_coverage. Which environments have the species but no accession?

        Making a map takes minutes, so it is made in the background and each call waits for it up to #{Jobs::WAIT} seconds. If it is not done by then, the answer is status "running": tell the user the map is being made, then call elc_map again straight away with exactly the same arguments (any change starts another map); there is no need to wait between calls, since each call does the waiting. "busy" means another map is being made (this server makes one at a time): call again the same way; it may take a few more calls. Never use a key before status is "done". Repeating a call within its snapshot window (30 days) returns the map already made, at once.

        With no arguments: the Peninsula and the Balearics (Spain's provinces from geoBoundaries, less Las Palmas, Santa Cruz de Tenerife, Ceuta and Melilla), at 30 arc-seconds (about 1 km), with CAPFITOGEN's default variables: climate #{Variables.defaults('climate').map(&:name).join(', ')}; terrain #{Variables.defaults('terrain').map(&:name).join(', ')}; soil #{Variables.defaults('soil').map(&:name).join(', ')}. Every map is read from its publisher (CHELSA, SoilGrids, IGN) when the ELC map is made. A cell missing any variable has no category, as in CAPFITOGEN: notably cities, where SoilGrids maps no soil, so points in a city centre fall in no unit.

        The answer (status "done"):
        - summary: the area (layer, units, cells), the grid, how many categories, and per component its variables, number of clusters, the BIC of each number of clusters, and the principal components kept.
        - legend: each category (code = climate, terrain and soil cluster numbers) with its cells and the mean of each variable; at most #{Publication::LEGEND_SHOWN} (legend_total says how many; all, with minimum and maximum, are in the files).
        - sources: every map read (publisher, licence, the files fetched). Acknowledge them.
        - files: key (the map's identifier: give it to assign_units as the layer), map_geotiff (the map), legend_csv, answer_json and nanopub (how it was made), and map: a web page of the map, to give the user. Write the key out in full.
      TEXT

      # Saves public files (the map, legend, answer, nanopub).
      annotations readOnlyHint: false, idempotentHint: true
      # The sources (climatologies, soil maps, terrain) change rarely: a map
      # answers repeats of the same call for 30 days.
      snapshot_window 30 * 86_400
      # A GET of this address with no query string, the FDP Index's liveness
      # check, must not start the default map.
      bare_get 'A GET of this address with no parameters at all makes no map: it is how the FDP Index and web ' \
               'crawlers check that the address is alive, and a map takes minutes of server time. To make the ' \
               'default map (the Peninsula and the Balearics at about 1 km), add any parameter, even an empty ' \
               'one (?area_layer=), POST {} to this address, or call the MCP tool elc_map with no arguments.'

      variable_help = lambda do |component|
        "#{component.capitalize} variables: built-in names (#{Variables.defaults(component).map(&:name).join(', ')}" \
          "#{', or any other built-in name' if component != 'terrain'}) or identifiers of map_layers layers that " \
          'give "a value per point". Omit for the defaults.'
      end

      param :area_layer, type: 'string',
                         description: 'A map_layers layer with units (e.g. provinces) whose units make the area. ' \
                                      'Default: Spain\'s provinces from geoBoundaries.'
      param :include_units, type: 'array', items: { type: 'string' },
                            description: 'Only these units of area_layer (identifiers or names as the layer writes ' \
                                         'them, e.g. "Madrid", "Toledo"). Default: all, less exclude_units.'
      param :exclude_units, type: 'array', items: { type: 'string' },
                            description: 'Units of area_layer to leave out. Default, for the default layer and no ' \
                                         "include_units: #{Area::DEFAULT_EXCLUDE.map { |u| "\"#{u}\"" }.join(', ')}."
      param :climate, type: 'array', items: { type: 'string' }, description: variable_help.call('climate')
      param :terrain, type: 'array', items: { type: 'string' }, description: variable_help.call('terrain')
      param :soil, type: 'array', items: { type: 'string' }, description: variable_help.call('soil')
      param :resolution_arcsec, type: 'integer', enum: Grid::RESOLUTIONS,
                                description: 'Cell size in arc-seconds: 30 (about 1 km, the default), 150, 300 or 600.'
      param :max_clusters, type: 'integer', minimum: 2, maximum: MapMaker::MAX_CLUSTERS,
                           description: 'The most clusters tried per component (CAPFITOGEN\'s maxg). Default 8.'
      param :seed, type: 'integer', description: 'Random seed, so the same call makes the same map. Default 1.'

      example 'The Peninsula and the Balearics at about 1 km, CAPFITOGEN defaults'
      example 'Two provinces at about 5 km', include_units: %w[Madrid Toledo], resolution_arcsec: 150
      example 'The Peninsula only, at about 10 km, with fewer variables and clusters',
              area_layer: Area::DEFAULT_LAYER, exclude_units: Area::DEFAULT_EXCLUDE + ['Balears, Illes'],
              climate: %w[annual_mean_temperature annual_precipitation], terrain: %w[elevation slope],
              soil: %w[silt sand], resolution_arcsec: 300, max_clusters: 6, seed: 7

      def self.run(args)
        state, value = Jobs.run(Mcp::SnapshotCache.key_for(tool_name, args)) { make(args) }
        case state
        when :done then value
        when :running then waiting('running', value, 'The map is still being made')
        else waiting('busy', value, 'Another map is being made, and this server makes one at a time')
        end
      rescue ArgumentError => e
        raise Mcp::ToolError, e.message
      rescue MapLayers::Unsupported => e
        raise Mcp::ToolError, "That cannot be mapped here: #{e.message}"
      rescue Http::Error => e
        raise Mcp::SourceError, "A source of the map failed (#{e.message}). Try again later."
      end

      def self.waiting(status, started, why)
        { 'status' => status, 'started' => started.utc.iso8601,
          'message' => "#{why} (started #{started.utc.iso8601}). Call elc_map again now with exactly the " \
                       "same arguments: each call waits up to #{Jobs::WAIT} s for the map, so there is no need " \
                       'to wait between calls. Tell the user the map is being made.' }
      end

      # Runs in the background (Jobs): makes, saves, answers.
      def self.make(args)
        started = Time.now
        made = maker(args).make
        publication = Publication.new(made, started: started, finished: Time.now)
        full = publication.answer
        files = publication.save(full)
        { 'status' => 'done' }.merge(publication.bounded(full)).merge('files' => Maps.with_link(files))
      end

      def self.maker(args)
        find = ->(iri) { MapLayers::Catalog.find(iri) }
        variables = Variables::COMPONENTS.to_h { |c| [c, args[c]] }
        MapMaker.new(find: find, area_layer: text(args['area_layer']) || Area::DEFAULT_LAYER,
                     include: list(args['include_units']),
                     exclude: args['exclude_units'] && list(args['exclude_units']),
                     variables: variables, arcsec: integer(args['resolution_arcsec'], 30),
                     max_clusters: integer(args['max_clusters'], 8), seed: integer(args['seed'], 1))
      end

      def self.text(value)
        value.to_s.strip.then { |v| v.empty? ? nil : v }
      end

      def self.list(value)
        Array(value).map { |v| v.to_s.strip }.reject(&:empty?)
      end

      def self.integer(value, default)
        return default if Mcp::Tool.blank?(value)

        Integer(value)
      rescue ArgumentError, TypeError
        raise Mcp::ToolError, "#{value.inspect} is not a whole number."
      end
    end
  end
end
