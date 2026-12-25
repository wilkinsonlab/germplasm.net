require_relative '../core/ldp_store'

module Maps
  # The files each step of an analysis saved, for a map page's list: so a
  # reader can open every result and its nanopublication (its sources,
  # licences and dates) from the map.
  module StepFiles
    module_function

    # A step's files: its CSV (described by +csv+), any +tif+, its complete
    # answer and its nanopub.
    # @return [Array<Hash>] [{step, label, url}]
    def of(key, step, csv:, tif: nil)
      file = lambda { |label, extension|
        { 'step' => step, 'label' => label, 'url' => LdpStore.url_for("#{key}.#{extension}") }
      }
      [file.call("CSV: #{csv}", 'csv'), (file.call(tif, 'tif') if tif),
       file.call('JSON: the complete answer', 'json'),
       file.call('Nanopublication: provenance (sources, licences, dates)', 'trig')].compact
    end

    def elc(key)
      return [] unless key

      of(key, 'ELC map (elc_map)', csv: 'the legend: each category and its mean values', tif: 'the map (GeoTIFF)')
    end

    def points(key, made_by)
      step = case made_by
             when 'occurrence_points' then 'Wild occurrences (occurrence_points, GBIF)'
             when 'species_location' then 'Bank accessions (species_location, FLAIR-GG banks)'
             else 'Points'
             end
      of(key, step, csv: 'the points, as found')
    end
  end
end
