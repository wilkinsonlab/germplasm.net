require_relative '../core/tool'
require_relative 'timing_query'

module GermplasmBankUtilities
  module Tools
    # When to go and collect a plant species in Spanish areas: the FLAIR-GG
    # banks' own collecting dates side by side with GBIF and iNaturalist, by
    # month. Asked for by Santiago (BGV curator) to plan seed-collecting
    # trips. Same name, wording and output as the VP's tool (0.4.9), except
    # that the saved files are in this server's own LDP folder.
    class CollectionTiming < Mcp::Tool
      tool_name 'collection_timing'
      title 'When to collect a plant species'
      summary 'Monthly flowering, fruiting and seed records, with coordinates, for a plant species in Spanish areas. ' \
              'Use only to plan collecting trips.'

      description <<~TEXT
        Use it when someone asks when to go and collect (or find in flower or fruit) a plant species, or which sites to sample on such a trip, in one or more Spanish provinces or autonomous communities, or around a point. Give up to #{TimingQuery::MAX_PLACES} places in one call to compare them; a circle given as well is one more area. Do not use it for where a species occurs (that is species_location) or for anything not about timing.

        summary has one sentence per area, worked out by the tool: the main flowering months and the months seed was collected, with sample sizes. Its last line is the Notebook key when the records were saved. Give the summary first, as the quick answer, including that line word for word.

        For each area it also returns rows of 12 monthly counts (January to December, all years pooled), each {n, months, ...}:
        - bank_seed_collections: dates the FLAIR-GG germplasm banks actually collected this species there. The most direct evidence of when seed was available, but shaped by when collecting trips happened to be scheduled. Dates with no real month (year only, or a 1 January placeholder) are set aside and counted in set_aside; collections lists the individual events (bank, accession, date).
        - gbif_seed_samples: seed or living samples in GBIF from other institutions. Also direct seed evidence, usually few.
        - inat_fruiting: iNaturalist photos tagged "fruits or seeds". Direct but sparse.
        - inat_flowering: photos tagged as flowering.
        - inat_observations: all iNaturalist sightings. People mostly photograph plants in flower, so this approximates the flowering season.
        - gbif_herbarium: pressed specimens, usually collected in flower or fruit.
        - gbif_other_observations: other sightings in GBIF (iNaturalist's own are not counted twice).
        bank_seed_collections and gbif_seed_samples also give years: the distinct years with records. One year usually means one collecting trip, so say so: a single trip is weak evidence for planning.
        Seed usually ripens weeks after the flowering peak; the bank and fruit rows show how long for this species.

        When an area has under #{TimingQuery::THIN} public records, a wider area is added (wider: true), labelled as such. current_season lists iNaturalist sightings in the area from the last recent_days days, to check what is happening this year. chart_url is a picture of all the rows (null when this server has no public address): give it to the user as a link. Copy every link exactly as given.

        records: every record with coordinates in these areas (bank collecting sites, dated or not; GBIF; iNaturalist) is saved as a public CSV, records_csv, with Darwin Core columns (decimalLatitude, decimalLongitude, eventDate, basisOfRecord, license, ...) for ecogeographical maps. answer_json is this answer, and nanopub is a nanopublication saying where both came from. key is the shared name of the three files. Write it out in full as plain text, labelled "Notebook key", not only inside a link: users copy it into Jupyter notebooks to load the records. Give the user these links and the key; do not download them. by_source counts the records; capped names sources that had more records than were saved; error means the files could not be saved (the counts above are still valid).

        Answer with: the summary sentences, the evidence and sample sizes behind each (say when they are small or come from a wider area), the chart link and the records links. Let the curator decide; do not pass the results to another tool unless asked. A row with {"error"} means that source failed; report it and use the rest.
      TEXT

      # Saves three public files per call (records, answer, nanopub).
      annotations readOnlyHint: false, idempotentHint: false

      param :species_name, required: true, type: 'string',
                           description: 'Scientific name, e.g. "Eruca vesicaria". ' \
                                        'Letters, spaces, dots and hyphens only.'
      param :places, type: 'array', items: { type: 'string' }, minItems: 1, maxItems: TimingQuery::MAX_PLACES,
                     description: 'Spanish provinces or autonomous communities, e.g. ["Burgos", "Albacete", ' \
                                  '"Almería"]. Use this, latitude/longitude/radius_km, or both.'
      param :latitude, type: 'number', description: 'Centre of a circular area, decimal degrees.'
      param :longitude, type: 'number', description: 'Centre of a circular area, decimal degrees.'
      param :radius_km, type: 'number', description: 'Radius of the circular area, 1 to 200 km.'
      param :recent_days, type: 'integer', minimum: 1, maximum: 365,
                          description: 'Days back for current_season sightings. ' \
                                       "Default #{TimingQuery::DEFAULT_RECENT_DAYS}."

      example 'Two provinces and 50 km around Madrid', species_name: 'Eruca vesicaria', places: %w[Burgos Albacete],
                                                       latitude: 40.41, longitude: -3.70, radius_km: 50, recent_days: 30

      def self.run(args)
        TimingQuery.new(args).run
      rescue ArgumentError => e
        raise Mcp::ToolError, e.message
      end
    end
  end
end
