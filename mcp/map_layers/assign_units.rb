require_relative '../core/tool'
require_relative 'assignment'
require_relative 'catalog'
require_relative 'point_set'
require_relative 'publication'
require_relative '../elc/saved_map'
require_relative '../maps/link'

module MapLayers
  module Tools
    # Places points in the units of one map layer. The building block for
    # gap analysis (which units have wild occurrences but no accessions?)
    # and for loss analysis (which accessions came from a burnt area?).
    class AssignUnits < Mcp::Tool
      # The answer goes to a language model, so its size is bounded: beyond
      # these, points and units are left to the saved files, which hold all
      # of them.
      POINTS_SHOWN = 100
      UNITS_SHOWN = 50

      tool_name 'assign_units'
      title 'Which area each point is in'
      summary 'Places points (collecting sites, occurrences) in the units of a map layer, e.g. which province ' \
              'or protected site each point is in.'

      description <<~TEXT
        Use map_layers first to choose the layer (or elc_map to make an ecogeographic one), then pass its identifier (or the ELC map's key) here with the points: either points_key, the key of a saved set of points (from occurrence_points or species_location: the usual way, since every point is used however many there are), or points, a short list written out (decimal latitude and longitude). Never copy points out of another answer into points: pass its key. The map is read from its publisher's own files or web service. If none of them can be read and the layer has an alternative (another publisher's map of the same units), the alternative is used and notes say so.

        The answer:
        - summary: how many points, how many fell in at least one unit, how many in none (at sea, outside the map), and units: each unit with its label and number of points, most first, at most #{UNITS_SHOWN} (units_total and units_not_shown say how many there are beyond that; all are in the saved files). A point can be in several units when units overlap (Natura 2000 sites do).
          A layer that gives a value per point (map_layers says gives: "a value per point", e.g. rainfall) has instead: points, with_value, without_value (outside the grid, or no data there) and values: min, p25, median, p75, max and mean of the points' values; units is empty.
        - points: each point with its units (and value, for such a layer), when there are at most #{POINTS_SHOWN} points; otherwise only in the saved files.
        - source: the map used (layer, title, publisher, license, the distribution and the file's address, when it was retrieved; layer_requested when an alternative was used; points: the key the points came from). Tell the user which map was used and acknowledge its publisher and licence.
        - notes: things to tell the user, e.g. that a source was down and another, or an older copy, was used.
        - files: key, assignments_csv (one row per point and unit; for a layer that gives values, a value column), answer_json and nanopub (where the results came from), and map: a web page showing the points in their units, to give the user. Write the key out in full as "Notebook key". files is null when this server keeps no files.

        For a gap analysis, place the wild occurrences and the bank accessions in the same layer, then pass both keys to unit_coverage.
      TEXT

      # Saves three public files per call (CSV, answer, nanopub).
      annotations readOnlyHint: false, idempotentHint: false

      param :layer, required: true, type: 'string',
                    description: 'The layer identifier, exactly as map_layers gives it; or the key of an ELC map, ' \
                                 'exactly as elc_map gave it (each point then gets its ELC category).'
      param :points_key, type: 'string',
                         description: 'The key of a saved set of points, exactly as occurrence_points or ' \
                                      "species_location gave it. Up to #{PointSet::MAX_POINTS} points. Give this " \
                                      'or points, not both.'
      param :points, type: 'array', minItems: 1, maxItems: Assignment::MAX_POINTS,
                     items: { type: 'object', required: %w[latitude longitude],
                              properties: { id: { type: 'string' }, latitude: { type: 'number' },
                                            longitude: { type: 'number' } } },
                     description: 'The points: [{"id": "BGV001", "latitude": 40.41, "longitude": -3.70}, ...]. ' \
                                  'id is optional (your own label, e.g. an accession number). Only for a few ' \
                                  'points typed in; for another tool\'s points, give points_key.'

      example 'Two points to provinces',
              layer: 'https://germplasm-net.github.io/germplasm-net-map-layers/fdp/catalogs/catalog.ttl#gadm-esp-2',
              points: [{ id: 'BGV001', latitude: 40.41, longitude: -3.70 },
                       { id: 'BGV002', latitude: 41.65, longitude: -0.88 }]
      example 'Points saved by occurrence_points, to provinces',
              layer: 'https://germplasm-net.github.io/germplasm-net-map-layers/fdp/catalogs/catalog.ttl#gadm-esp-2',
              points_key: '00000000-0000-4000-8000-000000000001'

      def self.run(args)
        layer = layer(args['layer'].to_s.strip)

        points, from = points(args)
        assignment = Assignment.run_with_alternatives(layer, points, find: ->(iri) { Catalog.find(iri) },
                                                                     max: [points.size, 1].max)
        answer(assignment, from)
      rescue ArgumentError => e
        raise Mcp::ToolError, e.message
      rescue NoSource => e
        raise Mcp::SourceError, e.message
      rescue Http::Error => e
        raise Mcp::SourceError, "The Germplasm.NET FDP Index, which lists the maps, failed (#{e.message}). " \
                                'Try again later.'
      end

      # A layer of the catalogue, or an ELC map that elc_map saved (its key).
      def self.layer(given)
        return Elc::SavedMap.layer(given) if Elc::SavedMap.key?(given)

        Catalog.find(given) or
          raise Mcp::ToolError, "Unknown layer #{given}. Call map_layers and use a layer it lists (or give the " \
                                'key of an ELC map from elc_map).'
      end

      # [points, where they came from (nil when given in the call)]
      def self.points(args)
        key = args['points_key'].to_s.strip
        given = !Mcp::Tool.blank?(args['points'])
        raise Mcp::ToolError, 'Give points_key or points, not both.' if given && !key.empty?
        raise Mcp::ToolError, 'Give points_key (a saved set of points) or points.' if !given && key.empty?
        return [Assignment.points(args['points']).map(&:to_h), nil] if given

        saved_points(key)
      end

      def self.saved_points(key)
        set = PointSet.load(key)
        raise Mcp::ToolError, "The points saved under #{key} have no usable coordinates." if set[:points].empty?

        [set[:points], set]
      end

      # The saved answer is complete; the one returned is bounded (see
      # POINTS_SHOWN, UNITS_SHOWN).
      def self.answer(assignment, from = nil)
        notes = assignment.notes.dup
        if from && from[:without_coordinates].positive?
          notes << "#{from[:without_coordinates]} rows of the saved set had no usable coordinates and were left out."
        end
        full = { 'summary' => assignment.summary, 'source' => source(assignment, from), 'notes' => notes,
                 'points' => assignment.rows }
        files = save(assignment, full, from)
        bounded(full).merge('files' => Maps.with_link(files))
      end

      def self.bounded(full)
        answer = full.dup
        answer.delete('points') if full['points'].size > POINTS_SHOWN
        units = full['summary']['units']
        return answer if units.size <= UNITS_SHOWN

        answer.merge('summary' => full['summary'].merge('units' => units.first(UNITS_SHOWN),
                                                        'units_total' => units.size,
                                                        'units_not_shown' => units.size - UNITS_SHOWN))
      end

      def self.source(assignment, from = nil)
        layer = assignment.layer
        { 'layer' => layer.iri, 'title' => layer.title, 'unit_kind' => layer.unit_kind,
          'layer_requested' => assignment.requested&.iri,
          'publisher' => layer.publisher_name || layer.publisher, 'license' => layer.license,
          'distribution' => distributions(assignment), 'files' => assignment.downloads.map(&:url),
          'retrieved' => assignment.downloads.map(&:retrieved).compact.min,
          'points' => from && { 'key' => from[:key], 'csv' => from[:url], 'made_by' => from[:source_tool] }.compact }
          .compact
      end

      # What was read; for a parent layer, each part's name first.
      def self.distributions(assignment)
        assignment.sources.map do |source|
          name = source.distribution.title || source.distribution.iri
          source.layer.equal?(assignment.layer) ? name : "#{source.layer.title}: #{name}"
        end.join('; ')
      end

      # The three public files, or nil when this server has no LDP.
      def self.save(assignment, answer, from = nil)
        return unless LdpStore.configured?

        Publication.new(assignment, points_url: from && from[:url]).publish(answer).transform_keys(&:to_s)
      rescue Http::Error => e
        { 'error' => "The results could not be saved (#{e.message}); the answer above is still valid." }
      end
    end
  end
end
