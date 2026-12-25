require 'csv'
require_relative '../core/answer_budget'
require_relative '../core/saved_result'
require_relative '../core/tool'
require_relative '../maps/link'

module MapLayers
  module Tools
    # The comparison at the heart of a gap analysis: of the units (provinces,
    # protected sites, provenance regions...) where a species grows wild,
    # which hold at least one bank accession, and which do not (the gaps).
    # Coverage is defined as in Alberto Cámara's gap-analysis notebook: the
    # share of units with wild occurrences that also have an accession.
    #
    # Both inputs are assign_units results, by key, made with the same layer:
    # the counting happens here, on every point, whatever the model saw.
    class UnitCoverage < Mcp::Tool
      LISTED = 50

      tool_name 'unit_coverage'
      title 'Gap analysis: which areas the banks cover'
      summary 'Compares wild occurrences with bank accessions unit by unit (two assign_units keys): coverage ' \
              'and the gaps.'

      description <<~TEXT
        The last step of a gap analysis. Before it: occurrence_points (wild occurrences, GBIF) and species_location (the banks' accessions) for the species; then assign_units with the SAME layer for each, giving two keys. Pass those two keys here. Every point is counted on the server, so the result is complete even when earlier answers were shortened: report the numbers given here, never counts of your own.

        Returns {"layer", "summary", "gaps", "covered", "banked_only", "notes", "files"}:
        - layer: the map used (title, unit kind, publisher, licence): acknowledge it.
        - summary: occurrence_units (units with wild occurrences), covered_units (of those, units with at least one accession), coverage_percent (covered / occurrence units), gap_units, occurrence_points (placed in a unit), occurrence_points_in_covered_units and its percent, accession_points, accession_units, banked_only_units, and points in no unit.
        - gaps: units with wild occurrences but no accession, most occurrences first (the collecting priorities), each {unit, label, occurrence_points, centre}. centre is the mean position of the unit's occurrences.
        - covered: units with both, each with occurrence_points and accession_points.
        - banked_only: units with accessions but no recorded wild occurrence (old collections, cultivated material, or units outside the areas searched).
        Each list shows at most #{LISTED}; *_not_shown says how many more there are, and files.units_csv has every unit.
        - notes: things to tell the user (e.g. GBIF's points were capped, or the two maps differ).
        - files: key, units_csv, answer_json, nanopub (which results this was built from, and so which sources to acknowledge), and map: a web page of the gaps on a map (units coloured by status, occurrences and accessions on top, aerial photos, waypoints for the field). Always give the user the map link. Write the key out in full as "Notebook key".

        Then, for the main gaps, collection_timing can say when the species can be collected there: give it the gap's centre as latitude and longitude, with a radius_km that fits the unit (Spain only).
      TEXT

      param :occurrences_key, required: true, type: 'string',
                              description: 'Key of assign_units for the wild occurrences (occurrence_points).'
      param :accessions_key, required: true, type: 'string',
                             description: 'Key of assign_units for the bank accessions (species_location), ' \
                                          'with the same layer.'

      # Saves three public files per call.
      annotations readOnlyHint: false, idempotentHint: false

      example 'Two assign_units results', occurrences_key: '00000000-0000-4000-8000-000000000001',
                                          accessions_key: '00000000-0000-4000-8000-000000000002'

      def self.run(args)
        started = Time.now
        wild = assignment(args['occurrences_key'], 'occurrences_key')
        banked = assignment(args['accessions_key'], 'accessions_key')
        check_same_layer(wild, banked)
        compare(wild, banked, started)
      end

      # An assign_units result: {key:, answer:, units: {unit => {label, points}}, in_no_unit:, points:}
      def self.assignment(key, what)
        answer, text = Mcp::SavedResult.load(key, what)
        unless answer.is_a?(Hash) && answer.dig('source', 'layer')
          raise Mcp::ToolError, "#{what} is not an assign_units result. Give the key assign_units returned."
        end

        refuse_values(answer, what)

        points = Hash.new { |h, k| h[k] = [] }
        labels = {}
        CSV.parse(text, headers: true).each do |row|
          point = row.values_at('id', 'latitude', 'longitude')
          points[point] << row['unit'] unless row['unit'].to_s.empty?
          points[point] # a point in no unit is still a point
          labels[row['unit']] = row['label'] unless row['unit'].to_s.empty?
        end
        { key: key.to_s.strip, answer: answer, labels: labels, points: points }
      end

      # A layer that gives a value per point (rainfall) has no units to compare.
      def self.refuse_values(answer, what)
        return unless answer['summary'].is_a?(Hash) && answer['summary'].key?('with_value')

        raise Mcp::ToolError, "#{what} is from \"#{answer.dig('source', 'title')}\", a map that gives a value per " \
                              'point (a measurement), not units, so there are no units to compare. Compare the ' \
                              'values instead (the saved CSV has each point\'s value).'
      end

      def self.check_same_layer(wild, banked)
        a = wild[:answer]['source']
        b = banked[:answer]['source']
        return if a['layer'] == b['layer']

        raise Mcp::ToolError, "The two results used different maps (\"#{a['title']}\" and \"#{b['title']}\"), so " \
                              'their units cannot be compared. Run assign_units again for one of them with the ' \
                              "other's layer."
      end

      # {unit => number of points in it}
      def self.counts(side)
        side[:points].values.flat_map(&:uniq).tally
      end

      def self.compare(wild, banked, started)
        occ = counts(wild)
        acc = counts(banked)
        labels = banked[:labels].merge(wild[:labels])
        unit = ->(u, extra) { { 'unit' => u, 'label' => labels[u] }.merge(extra) }
        centres = centres(wild)
        gaps = (occ.keys - acc.keys).sort_by { |u| [-occ[u], labels[u].to_s] }
                                    .map { |u| unit.call(u, 'occurrence_points' => occ[u], 'centre' => centres[u]) }
        covered = (occ.keys & acc.keys).sort_by { |u| [-occ[u], labels[u].to_s] }
                                       .map do |u|
          unit.call(u, 'occurrence_points' => occ[u],
                       'accession_points' => acc[u])
        end
        banked_only = (acc.keys - occ.keys).sort_by { |u| [-acc[u], labels[u].to_s] }
                                           .map { |u| unit.call(u, 'accession_points' => acc[u]) }
        full = { 'layer' => layer(wild), 'summary' => totals(wild, banked, occ, acc, covered),
                 'gaps' => gaps, 'covered' => covered, 'banked_only' => banked_only,
                 'notes' => notes(wild, banked), 'inputs' => inputs(wild, banked) }
        files = save(full, wild, banked, occ, acc, labels, started)
        bounded(full).merge('files' => Maps.with_link(files))
      end

      # {unit => {'latitude', 'longitude'}}: the mean of the unit's wild
      # points, a place to ask collection_timing about.
      def self.centres(side)
        sums = Hash.new { |h, k| h[k] = [0.0, 0.0, 0] }
        side[:points].each do |(_id, lat, lon), units|
          units.uniq.each do |u|
            sums[u][0] += lat.to_f
            sums[u][1] += lon.to_f
            sums[u][2] += 1
          end
        end
        sums.transform_values { |la, lo, n| { 'latitude' => (la / n).round(3), 'longitude' => (lo / n).round(3) } }
      end

      def self.layer(side)
        source = side[:answer]['source']
        source.slice('layer', 'title', 'unit_kind', 'publisher', 'license', 'layer_requested')
      end

      def self.totals(wild, banked, occ, acc, covered)
        placed = wild[:points].values.count(&:any?)
        in_covered = wild[:points].values.count { |units| units.intersect?(covered.map { |c| c['unit'] }) }
        { 'occurrence_units' => occ.size, 'covered_units' => covered.size,
          'coverage_percent' => percent(covered.size, occ.size), 'gap_units' => occ.size - covered.size,
          'occurrence_points' => placed, 'occurrence_points_in_covered_units' => in_covered,
          'occurrence_points_in_covered_units_percent' => percent(in_covered, placed),
          'occurrence_points_in_no_unit' => wild[:points].size - placed,
          'accession_points' => banked[:points].values.count(&:any?), 'accession_units' => acc.size,
          'banked_only_units' => (acc.keys - occ.keys).size,
          'accession_points_in_no_unit' => banked[:points].values.count(&:empty?) }
      end

      def self.percent(part, whole)
        whole.zero? ? nil : (100.0 * part / whole).round(1)
      end

      def self.notes(wild, banked)
        notes = []
        a = wild[:answer]['source']
        b = banked[:answer]['source']
        if a['distribution'] != b['distribution']
          notes << "The two results read the map from different sources (#{a['distribution']}; " \
                   "#{b['distribution']}); unit identifiers can differ between them."
        end
        notes << capped_note(a['points'])
        notes << 'occurrences_key was made from species_location (bank accessions): check the keys are not swapped.' \
          if a.dig('points', 'made_by') == 'species_location'
        notes.compact
      end

      # The occurrence_points answer behind the wild side, if it was capped.
      def self.capped_note(points)
        return unless points.is_a?(Hash) && points['key']

        saved = LdpStore.get_json("#{points['key']}.json")
        return unless saved.dig('summary', 'capped')

        "The wild occurrences were capped: GBIF holds #{saved.dig('summary', 'gbif_records')}, " \
          "#{saved.dig('summary', 'points')} were used. Units with only uncounted records may be missing."
      rescue Http::Error, JSON::ParserError
        nil
      end

      def self.inputs(wild, banked)
        { 'occurrences' => wild[:key], 'accessions' => banked[:key] }
      end

      # The answer with at most LISTED of each list (fewer if needed to fit
      # the answer budget), saying how many more there are.
      def self.bounded(full)
        cut = lambda do |n|
          answer = full.dup
          %w[gaps covered banked_only].each do |list|
            next if full[list].size <= n

            answer[list] = full[list].first(n)
            answer["#{list}_not_shown"] = full[list].size - n
          end
          answer
        end
        shown = [LISTED, Mcp::AnswerBudget.largest_fitting(LISTED) { |n| cut.call(n) }].min
        cut.call(shown)
      end

      def self.status(unit, occ, acc)
        return 'banked_only' unless occ.key?(unit)

        acc.key?(unit) ? 'covered' : 'gap'
      end

      def self.save(full, wild, banked, occ, acc, labels, started)
        units = (occ.keys | acc.keys).sort_by { |u| [-occ.fetch(u, 0), labels[u].to_s] }
        rows = units.map { |u| [u, labels[u], occ.fetch(u, 0), acc.fetch(u, 0), status(u, occ, acc)] }
        inputs = [wild, banked].map { |side| LdpStore.url_for("#{side[:key]}.csv") }
        nanopubs = [wild, banked].map { |side| LdpStore.url_for("#{side[:key]}.trig") }
        Mcp::SavedResult.save(
          title: "Coverage of #{full['layer']['title']} units", started: started, finished: Time.now,
          method: 'Units with wild occurrences were compared with units with bank accessions (coverage = units ' \
                  'with both / units with occurrences), by the Germplasm.NET MCP server\'s unit_coverage tool.',
          derived_from: inputs + nanopubs, used: inputs,
          rights: 'Built from the results described in the nanopublications it derives from: acknowledge the ' \
                  "map's publisher, GBIF and the FLAIR-GG banks as they say.",
          csv_name: 'units_csv', header: %w[unit label occurrence_points accession_points status], rows: rows,
          answer: full
        )
      end
    end
  end
end
