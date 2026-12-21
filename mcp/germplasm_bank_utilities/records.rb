require 'csv'
require_relative '../inaturalist/client'

module GermplasmBankUtilities
  # One row per record with coordinates, for overlaying on
  # ecogeographical maps (e.g. the FLAIR-GG-Analytics notebooks, which
  # build a GeoDataFrame from decimalLatitude/decimalLongitude, EPSG:4326).
  #
  # Columns are Darwin Core terms where one exists, plus +source+, +area+
  # and +phenology+. Every row keeps its source's licence, link and (for
  # iNaturalist and GBIF) observer, so credit travels with the data.
  module Records
    COLUMNS = %w[
      source area scientificName decimalLatitude decimalLongitude coordinateUncertaintyInMeters
      eventDate month basisOfRecord phenology datasetID institutionCode catalogNumber occurrenceID
      references recordedBy license informationWithheld verbatimLatitude verbatimLongitude georeferenceRemarks
    ].freeze

    INAT_LICENSES = {
      'cc0' => 'http://creativecommons.org/publicdomain/zero/1.0/',
      'cc-by' => 'http://creativecommons.org/licenses/by/4.0/',
      'cc-by-nc' => 'http://creativecommons.org/licenses/by-nc/4.0/',
      'cc-by-sa' => 'http://creativecommons.org/licenses/by-sa/4.0/',
      'cc-by-nd' => 'http://creativecommons.org/licenses/by-nd/4.0/',
      'cc-by-nc-sa' => 'http://creativecommons.org/licenses/by-nc-sa/4.0/',
      'cc-by-nc-nd' => 'http://creativecommons.org/licenses/by-nc-nd/4.0/'
    }.freeze

    module_function

    # @param record [Hash] from {BankCollections}
    def from_bank(record)
      month = record[:month].is_a?(Integer) ? record[:month] : nil
      remarks = "read as #{record[:coordinate_format]} by the Germplasm.NET MCP server"
      remarks += "; first of #{record[:sites]} sites listed" if record[:sites].to_i > 1
      {
        'source' => 'FLAIR-GG bank', 'scientificName' => record[:scientific_name],
        'decimalLatitude' => record[:latitude], 'decimalLongitude' => record[:longitude],
        'eventDate' => record[:date], 'month' => month, 'basisOfRecord' => 'LIVING_SPECIMEN',
        'datasetID' => record[:bank], 'catalogNumber' => record[:accession],
        'verbatimLatitude' => record[:verbatim_latitude], 'verbatimLongitude' => record[:verbatim_longitude],
        'georeferenceRemarks' => remarks
      }
    end

    # @param occurrence [Hash] a GBIF occurrence search result
    def from_gbif(occurrence)
      {
        'source' => 'GBIF', 'scientificName' => occurrence['scientificName'],
        'decimalLatitude' => occurrence['decimalLatitude'], 'decimalLongitude' => occurrence['decimalLongitude'],
        'coordinateUncertaintyInMeters' => occurrence['coordinateUncertaintyInMeters'],
        'eventDate' => occurrence['eventDate'], 'month' => occurrence['month'],
        'basisOfRecord' => occurrence['basisOfRecord'],
        'datasetID' => "https://www.gbif.org/dataset/#{occurrence['datasetKey']}",
        'institutionCode' => occurrence['institutionCode'], 'catalogNumber' => occurrence['catalogNumber'],
        'occurrenceID' => occurrence['occurrenceID'],
        'references' => "https://www.gbif.org/occurrence/#{occurrence['key']}",
        'recordedBy' => occurrence['recordedBy'], 'license' => occurrence['license']
      }
    end

    # @param observation [Hash] an iNaturalist API v1 observation
    def from_inat(observation)
      lng, lat = observation.dig('geojson', 'coordinates')
      date = observation['observed_on'].to_s
      {
        'source' => 'iNaturalist', 'scientificName' => observation.dig('taxon', 'name'),
        'decimalLatitude' => lat, 'decimalLongitude' => lng,
        'coordinateUncertaintyInMeters' => observation['public_positional_accuracy'] ||
          observation['positional_accuracy'],
        'eventDate' => date, 'month' => date[5, 2]&.to_i&.nonzero?, 'basisOfRecord' => 'HUMAN_OBSERVATION',
        'phenology' => phenology(observation).join('|'),
        'occurrenceID' => observation['uri'], 'references' => observation['uri'],
        'recordedBy' => observation.dig('user', 'login'),
        'license' => INAT_LICENSES.fetch(observation['license_code'].to_s, 'all rights reserved'),
        'informationWithheld' => observation['obscured'] ? 'location obscured by iNaturalist' : nil
      }
    end

    def phenology(observation)
      Array(observation['annotations']).filter_map do |a|
        next unless a['controlled_attribute_id'] == Inaturalist::Client::PHENOLOGY_TERM

        Inaturalist::Client::PHENOLOGY_LABELS[a['controlled_value_id']]
      end
    end

    # @param rows [Array<Hash>] rows from the from_* methods, with 'area' set
    # @return [String] CSV with {COLUMNS} as the header
    def to_csv(rows)
      CSV.generate do |csv|
        csv << COLUMNS
        rows.each { |row| csv << row.values_at(*COLUMNS) }
      end
    end
  end
end
