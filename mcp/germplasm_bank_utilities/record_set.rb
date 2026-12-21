module GermplasmBankUtilities
  # The records with coordinates gathered for one answer, from the three
  # sources' threads. A record found in more than one area (a province
  # and its community) appears once, listing every area.
  class RecordSet
    def initialize
      @rows = {}
      @capped = []
      @errors = {}
      @lock = Mutex.new
    end

    # @param rows [Array<Hash>] {Records} rows
    # @param capped [Boolean] true if the source had more than was fetched
    def add(source, area_label, rows, capped: false)
      @lock.synchronize do
        rows.each do |row|
          next unless row['decimalLatitude'] && row['decimalLongitude']

          key = [row['source'], row['references'] || row['datasetID'], row['catalogNumber'], row['eventDate']]
          (@rows[key] ||= row.merge('area' => [])).fetch('area') << area_label
        end
        @capped << "#{source} in #{area_label}" if capped
      end
    end

    def error(source, message)
      @lock.synchronize { @errors[source] = message[0, 200] }
    end

    # @return [Array<Hash>] rows, the areas joined with "; "
    def rows
      @rows.values.map { |row| row.merge('area' => row['area'].uniq.join('; ')) }
    end

    # @return [Hash] counts by source, what was capped, what failed
    def summary
      { rows: @rows.size, by_source: @rows.values.group_by { |r| r['source'] }.transform_values(&:size),
        capped: @capped, errors: @errors }
    end
  end
end
