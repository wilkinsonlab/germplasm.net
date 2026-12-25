require 'csv'
require 'uri'
require_relative '../core/ldp_store'
require_relative '../core/saved_result'
require_relative 'step_files'

module Maps
  # The points of a saved assign_units result, each with its units and with
  # the details of the set it came from (occurrence_points or
  # species_location): GBIF's record for an occurrence; the bank and the
  # coordinates as written for an accession.
  module SavedPoints
    OCCURRENCE_DETAILS = %w[year basis_of_record coordinate_uncertainty_m dataset_key].freeze

    module_function

    # @param answer [Hash, nil] the result's saved answer, if already read
    # @return [Hash] {points: [{id, lat, lon, units, ...details}], labels: {unit => label}, made_by:,
    #   species:, points_answer: (the answer of the set the points came from), files:}
    def read(key, answer = nil)
      answer, text = answer ? [answer, LdpStore.get_text("#{key}.csv")] : Mcp::SavedResult.load(key, 'key')
      origin = answer.dig('source', 'points') || {}
      details = origin['key'] ? details(origin['key']) : {}
      points, labels = placed(text, details)
      made_by = origin['made_by']
      { points: points, labels: labels, made_by: made_by, species: details[:species], points_answer: details[:answer],
        files: StepFiles.of(key, "Points placed in the units (assign_units, #{made_by || 'points'})",
                            csv: 'each point and its unit') +
          (origin['key'] ? StepFiles.points(origin['key'], made_by) : []) }
    end

    # The CSV's rows (one per point and unit) as points with their units.
    def placed(text, details)
      points = {}
      labels = {}
      CSV.parse(text, headers: true).each do |row|
        lat, lon = position(row['latitude'], row['longitude'])
        next unless lat

        id = row['id'].to_s
        point = (points[[id, lat, lon]] ||= base(id, lat, lon).merge(details[join_key(id, lat, lon)] || {}))
        next if row['unit'].to_s.empty?

        point['units'] |= [row['unit']]
        labels[row['unit']] = row['label']
      end
      [points.values, labels]
    end

    def base(id, lat, lon)
      { 'id' => id, 'lat' => lat, 'lon' => lon, 'units' => [] }
    end

    # Each saved point's details, by id and position.
    def details(points_key)
      answer, text = Mcp::SavedResult.load(points_key, 'key')
      out = { species: species_of(answer), answer: answer }
      CSV.parse(text, headers: true).each do |row|
        lat, lon = decimal_position(row)
        next unless lat

        id = (row['id'] || row['accession_number']).to_s
        out[join_key(id, lat, lon)] = row['bank'] ? accession(row) : row.to_h.slice(*OCCURRENCE_DETAILS).compact
      end
      out
    rescue Mcp::ToolError
      {} # the points' file is gone: draw the points without their details
    end

    def species_of(answer)
      return unless answer.is_a?(Hash)

      answer.dig('species', 'gbif_name') || answer['species_name']
    end

    # species_location's CSV has the bank's own coordinates and the decimals read from them.
    def decimal_position(row)
      position(row['decimal_latitude'] || row['latitude'], row['decimal_longitude'] || row['longitude'])
    end

    def position(lat, lon)
      la = Float(lat, exception: false)
      lo = Float(lon, exception: false)
      [la, lo] if la && lo
    end

    def accession(row)
      { 'bank' => bank_name(row['bank']), 'bank_service' => row['bank'],
        'as_written' => [row['latitude'], row['longitude']].compact.join(' '),
        'coordinate_format' => row['coordinate_format'] }.compact
    end

    # "bgv" from https://bgv.linkeddata.systems/api-local/species_location
    def bank_name(service)
      URI(service.to_s).host.to_s.split('.').first || service
    rescue URI::InvalidURIError
      service
    end

    def join_key(id, lat, lon)
      "#{id}|#{lat.round(6)}|#{lon.round(6)}"
    end
  end
end
