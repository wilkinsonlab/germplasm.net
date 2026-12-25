require 'csv'
require_relative '../core/ldp_store'
require_relative '../core/saved_result'
require_relative 'elc_view'
require_relative 'saved_points'
require_relative 'step_files'
require_relative 'study_area'

module Maps
  # What a map page draws, gathered from the files a result saved in the LDP,
  # by its key. Nothing new is stored: the page is a view of saved results,
  # as the collection_timing chart is.
  #
  # Three kinds of result can be drawn:
  # - unit_coverage: the units coloured as covered, gap or banked only, with
  #   the wild occurrences and the bank accessions on top;
  # - assign_units: the units with the points placed in them;
  # - elc_map: the ELC categories alone.
  # When the units come from an ELC map (a grid), they are drawn as a picture
  # (UnitImage); for maps of outlines (provinces, protected sites...) only the
  # points are drawn for now, coloured by their unit.
  #
  # The page's data: {kind, key, title, layer, summary, units, points, raster, study_area, files, notes}
  # - units: [{unit, label, status, occurrences, accessions, gap, centre, representative}] (gap: the rank
  #   of a gap, 1 = most occurrences, as unit_coverage lists them)
  # - points: {"occurrences" => [{id, lat, lon, units, ...details}], "accessions" => [...]} (SavedPoints)
  # - raster: ElcView.raster for an ELC map, else nil
  # - study_area: StudyArea.of, the outline of where the wild occurrences were searched, or nil
  # - files: [{step, label, url}], every file each step saved, nanopubs included (StepFiles)
  module MapData
    # A key that holds something else (a GBIF point set, a chart...).
    class NotDrawable < StandardError; end

    NO_OUTLINE = 'The area where the wild occurrences were searched could not be outlined (only GADM areas can be, ' \
                 'from a GADM layer in the map-layer catalogue): unit colours apply only where they were ' \
                 'searched.'.freeze

    module_function

    # @raise [NotDrawable, Mcp::ToolError (nothing under the key), Mcp::SourceError]
    def build(key)
      answer, = Mcp::SavedResult.load(key, 'key')
      raise NotDrawable, 'this key holds no result that can be drawn' unless answer.is_a?(Hash)

      if answer['kind'] == 'elc_map' then elc_only(key, answer)
      elsif answer['inputs'].is_a?(Hash) && answer['layer'].is_a?(Hash) then coverage(key, answer)
      elsif answer.dig('source', 'layer') then assignment_only(key, answer)
      else raise NotDrawable, 'only the results of unit_coverage, assign_units and elc_map can be drawn'
      end
    end

    # ---- the three kinds ----------------------------------------------------------------------

    def coverage(key, answer)
      wild = SavedPoints.read(answer.dig('inputs', 'occurrences'))
      banked = SavedPoints.read(answer.dig('inputs', 'accessions'))
      units = units_csv(key, answer)
      add_representatives(units, wild[:points])
      elc_key = ElcView.key_of(answer.dig('layer', 'layer'))
      species = wild[:species] || banked[:species]
      page(kind: 'unit_coverage', key: key, title: species ? "Gap analysis: #{species}" : 'Gap analysis',
           layer: answer['layer'], summary: answer['summary'], units: units,
           points: { 'occurrences' => wild[:points], 'accessions' => banked[:points] }, elc_key: elc_key,
           notes: Array(answer['notes']), study_area: study_area(wild),
           files: StepFiles.of(key, 'Gap analysis (unit_coverage)', csv: 'the units, with their status') +
                  wild[:files] + banked[:files] + StepFiles.elc(elc_key))
    end

    def assignment_only(key, answer)
      side = SavedPoints.read(key, answer)
      name = side[:made_by] == 'species_location' ? 'accessions' : 'occurrences'
      counts = side[:points].flat_map { |p| p['units'] }.tally
      units = counts.map { |u, n| { 'unit' => u, 'label' => side[:labels][u], 'status' => 'with_points', name => n } }
      elc_key = ElcView.key_of(answer.dig('source', 'layer'))
      page(kind: 'assign_units', key: key, title: side[:species] || answer.dig('source', 'title'),
           layer: answer['source'].slice('layer', 'title', 'unit_kind', 'publisher', 'license'),
           summary: answer['summary'], units: units.sort_by { |u| -u[name] }, points: { name => side[:points] },
           elc_key: elc_key, notes: [], files: side[:files] + StepFiles.elc(elc_key),
           study_area: name == 'occurrences' ? study_area(side) : nil)
    end

    def elc_only(key, answer)
      units = Array(answer['legend']).map do |row|
        { 'unit' => row['category'].to_s, 'label' => ElcView.label(row), 'status' => 'category',
          'cells' => row['cells'] }
      end
      title = "ELC map#{" of #{answer.dig('summary', 'area', 'title')}" if answer.dig('summary', 'area', 'title')}"
      page(kind: 'elc_map', key: key, title: title,
           layer: { 'layer' => LdpStore.url_for("#{key}.json"), 'title' => title, 'unit_kind' => 'ELC category',
                    'publisher' => 'Germplasm.NET elc_map' },
           summary: { 'categories' => units.size }, units: units, points: {}, elc_key: key,
           notes: [], files: StepFiles.elc(key), elc_answer: answer)
    end

    # ---- parts --------------------------------------------------------------------------------

    def page(kind:, key:, title:, layer:, summary:, units:, points:, elc_key:, notes:, files:, elc_answer: nil,
             study_area: nil)
      raster = elc_key && ElcView.raster(elc_key, points.values.flatten, elc_answer)
      { 'kind' => kind, 'key' => key, 'title' => title, 'layer' => layer, 'summary' => summary,
        'units' => units, 'points' => points, 'raster' => raster, 'study_area' => study_area,
        'files' => files.uniq { |f| f['url'] },
        'notes' => notes + notes_of(layer, raster, study_area, points) }
    end

    def notes_of(layer, raster, study_area, points)
      notes = []
      unless raster
        notes << "The outlines of \"#{layer['title']}\" are not drawn yet: each point is coloured by its unit, " \
                 "and a point's popup names the unit."
      end
      notes << NO_OUTLINE if points['occurrences'] && !study_area
      notes
    end

    def study_area(side)
      lon_lat = side[:points].map { |p| [p['lon'], p['lat']] }
      return if lon_lat.empty?

      lons = lon_lat.map(&:first)
      lats = lon_lat.map(&:last)
      StudyArea.of(side[:points_answer], within: [lons.min, lats.min, lons.max, lats.max])
    end

    # For each gap, a real occurrence to label it on the map: the one
    # nearest the mean of the gap's occurrences (the mean itself may lie
    # outside the unit; an occurrence never does).
    def add_representatives(units, occurrences)
      units.each do |u|
        next unless u['gap'] && u['centre']

        lat = u['centre']['latitude']
        lon = u['centre']['longitude']
        stretch = Math.cos(lat * Math::PI / 180)
        best = occurrences.select { |p| p['units'].include?(u['unit']) }
                          .min_by { |p| ((p['lat'] - lat)**2) + (((p['lon'] - lon) * stretch)**2) }
        u['representative'] = { 'id' => best['id'], 'latitude' => best['lat'], 'longitude' => best['lon'] } if best
      end
    end

    # unit_coverage's units CSV, every unit (the answer lists at most 50 of
    # each kind), with the centre the answer gave each listed gap.
    def units_csv(key, answer)
      centres = Array(answer['gaps']).to_h { |g| [g['unit'], g['centre']] }
      gap = 0
      CSV.parse(LdpStore.get_text("#{key}.csv"), headers: true).map do |row|
        { 'unit' => row['unit'], 'label' => row['label'], 'status' => row['status'],
          'occurrences' => row['occurrence_points'].to_i, 'accessions' => row['accession_points'].to_i,
          'gap' => (gap += 1 if row['status'] == 'gap'), 'centre' => centres[row['unit']] }.compact
      end
    end
  end
end
