require_relative '../core/tool'
require_relative 'assignment'
require_relative 'catalog'
require_relative 'publication'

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
        Use map_layers first to choose the layer, then pass its identifier here with your points (decimal latitude and longitude). The map is read from its publisher's own files or web service.

        The answer:
        - summary: how many points, how many fell in at least one unit, how many in none (at sea, outside the map), and units: each unit with its label and number of points, most first, at most #{UNITS_SHOWN} (units_total and units_not_shown say how many there are beyond that; all are in the saved files). A point can be in several units when units overlap (Natura 2000 sites do).
        - points: each point with its units, when there are at most #{POINTS_SHOWN} points; otherwise only in the saved files.
        - source: the map used (layer, title, publisher, license, the distribution and the file's address, when it was retrieved). Tell the user which map was used and acknowledge its publisher and licence.
        - notes: things to tell the user, e.g. that a source was down and another, or an older copy, was used.
        - files: key, assignments_csv (one row per point and unit), answer_json and nanopub (where the results came from). Write the key out in full as "Notebook key". files is null when this server keeps no files.
      TEXT

      # Saves three public files per call (CSV, answer, nanopub).
      annotations readOnlyHint: false, idempotentHint: false

      param :layer, required: true, type: 'string',
                    description: 'The layer identifier, exactly as map_layers gives it.'
      param :points, required: true, type: 'array', minItems: 1, maxItems: Assignment::MAX_POINTS,
                     items: { type: 'object', required: %w[latitude longitude],
                              properties: { id: { type: 'string' }, latitude: { type: 'number' },
                                            longitude: { type: 'number' } } },
                     description: 'The points: [{"id": "BGV001", "latitude": 40.41, "longitude": -3.70}, ...]. ' \
                                  'id is optional (your own label, e.g. an accession number).'

      example 'Two points to provinces',
              layer: 'https://germplasm-net.github.io/germplasm-net-map-layers/fdp/catalogs/catalog.ttl#gadm-esp-2',
              points: [{ id: 'BGV001', latitude: 40.41, longitude: -3.70 },
                       { id: 'BGV002', latitude: 41.65, longitude: -0.88 }]

      def self.run(args)
        layer = Catalog.find(args['layer'].to_s.strip)
        raise Mcp::ToolError, "Unknown layer #{args['layer']}. Call map_layers and use a layer it lists." unless layer

        assignment = Assignment.new(layer, args['points']).run
        answer(assignment)
      rescue ArgumentError => e
        raise Mcp::ToolError, e.message
      rescue NoSource => e
        raise Mcp::SourceError, e.message
      rescue Http::Error => e
        raise Mcp::SourceError, "The Germplasm.NET FDP Index, which lists the maps, failed (#{e.message}). " \
                                'Try again later.'
      end

      # The saved answer is complete; the one returned is bounded (see
      # POINTS_SHOWN, UNITS_SHOWN).
      def self.answer(assignment)
        full = { 'summary' => assignment.summary, 'source' => source(assignment), 'notes' => assignment.notes,
                 'points' => assignment.rows }
        files = save(assignment, full)
        bounded(full).merge('files' => files)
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

      def self.source(assignment)
        layer = assignment.layer
        { 'layer' => layer.iri, 'title' => layer.title, 'unit_kind' => layer.unit_kind,
          'publisher' => layer.publisher_name || layer.publisher, 'license' => layer.license,
          'distribution' => distributions(assignment), 'files' => assignment.downloads.map(&:url),
          'retrieved' => assignment.downloads.map(&:retrieved).compact.min }.compact
      end

      # What was read; for a parent layer, each part's name first.
      def self.distributions(assignment)
        assignment.sources.map do |source|
          name = source.distribution.title || source.distribution.iri
          source.layer.equal?(assignment.layer) ? name : "#{source.layer.title}: #{name}"
        end.join('; ')
      end

      # The three public files, or nil when this server has no LDP.
      def self.save(assignment, answer)
        return unless LdpStore.configured?

        Publication.new(assignment).publish(answer).transform_keys(&:to_s)
      rescue Http::Error => e
        { 'error' => "The results could not be saved (#{e.message}); the answer above is still valid." }
      end
    end
  end
end
