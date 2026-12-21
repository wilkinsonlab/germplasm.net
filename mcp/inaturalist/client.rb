require 'date'
require_relative '../core/http'

module Inaturalist
  # iNaturalist API v1: taxon and place lookup, month-of-year histograms
  # (all verifiable observations, and those annotated as flowering or
  # fruiting), and recent observations for the current-season check.
  # Moved from the FLAIR-GG VP (lib/mcp_tools/timing/inaturalist.rb, 0.4.9).
  #
  # iNaturalist asks API users to stay at or under about one request a
  # second, so every call goes through {#throttled_get}. One instance is
  # used for one tool call; it remembers lookups so a place shared by
  # several requested areas (e.g. a community) is fetched once.
  class Client
    API = 'https://api.inaturalist.org/v1'.freeze
    MIN_INTERVAL = 1.0
    SPAIN_PLACE_ID = 6774

    # "Flowers and Fruits" controlled term and its values.
    PHENOLOGY_TERM = 12
    FLOWERS = 13
    FRUITS = 14
    PHENOLOGY_LABELS = { 13 => 'flowers', 14 => 'fruits or seeds', 15 => 'flower buds',
                         21 => 'no flowers or fruits' }.freeze

    RECENT_LIMIT = 10

    SLEEP = ->(seconds) { sleep(seconds) }
    MONOTONIC = -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) }

    def initialize(sleeper: SLEEP, clock: MONOTONIC)
      @sleeper = sleeper
      @clock = clock
      @last_call = nil
      @cache = {}
    end

    # @return [Hash, nil] {id:, name:, rank:} for the exact name, else nil
    def taxon(name)
      body = throttled_get('/taxa', q: name, rank: 'species,subspecies,variety,form', per_page: 10)
      hit = body['results'].find { |t| t['name'].casecmp?(name) }
      hit && { id: hit['id'], name: hit['name'], rank: hit['rank'] }
    end

    # The iNaturalist place in Spain whose name matches, preferring
    # provinces (admin level 20) and communities (10).
    # @return [Hash, nil] {place_id:, name:}
    def place(name)
      @cache[[:place, name]] ||= begin
        body = throttled_get('/places/autocomplete', q: name)
        spanish = body['results'].select { |p| p['display_name'].to_s.match?(/(, ES|Spain|España)\z/) }
        hit = spanish.find { |p| [10, 20].include?(p['admin_level']) } || spanish.first
        hit ? { place_id: hit['id'], name: hit['display_name'] } : :none
      end
      @cache[[:place, name]] == :none ? nil : @cache[[:place, name]]
    end

    # Monthly counts: all verifiable observations, flowering, fruiting.
    # @param filter [Hash] {place_id:} or {lat:, lng:, radius:}
    # @return [Hash] row name => {n:, months: [12 counts]}
    def monthly_rows(taxon_id:, filter:)
      {
        inat_observations: histogram(taxon_id, filter, {}),
        inat_flowering: histogram(taxon_id, filter, term_id: PHENOLOGY_TERM, term_value_id: FLOWERS),
        inat_fruiting: histogram(taxon_id, filter, term_id: PHENOLOGY_TERM, term_value_id: FRUITS)
      }
    end

    # Observations from +since+ (a Date) onwards, newest first.
    # @return [Hash] {total:, observations: [...]}
    def recent(taxon_id:, filter:, since:)
      body = throttled_get('/observations', {
        taxon_id: taxon_id, verifiable: true, d1: since.iso8601, order_by: 'observed_on',
        order: 'desc', per_page: RECENT_LIMIT
      }.merge(filter))
      {
        total: body['total_results'],
        observations: body['results'].map { |o| summarize_observation(o) }
      }
    end

    PAGE = 200 # iNaturalist's maximum

    # Verifiable observations with their coordinates, oldest first.
    # @return [Hash] {records: [observation hashes], capped: bool}
    def observations(taxon_id:, filter:, cap:)
      records = []
      page = 1
      loop do
        body = throttled_get('/observations', { taxon_id: taxon_id, verifiable: true, per_page: PAGE, page: page,
                                                order_by: 'id', order: 'asc' }.merge(filter))
        results = Array(body['results'])
        records.concat(results)
        total = body['total_results'].to_i
        done = records.size >= [cap, total].min || results.empty?
        return { records: records.first(cap), capped: total > cap } if done

        page += 1
      end
    end

    private

    def histogram(taxon_id, filter, extra)
      body = throttled_get('/observations/histogram', {
        taxon_id: taxon_id, verifiable: true, date_field: 'observed', interval: 'month_of_year'
      }.merge(filter).merge(extra))
      counts = body.dig('results', 'month_of_year') || {}
      months = (1..12).map { |m| counts[m.to_s].to_i }
      { n: months.sum, months: months }
    end

    def summarize_observation(obs)
      tags = Array(obs['annotations']).filter_map do |a|
        PHENOLOGY_LABELS[a['controlled_value_id']] if a['controlled_attribute_id'] == PHENOLOGY_TERM
      end
      { date: obs['observed_on'], place: obs['place_guess'], phenology: tags, url: obs['uri'] }
    end

    def throttled_get(path, params)
      if @last_call
        wait = MIN_INTERVAL - (@clock.call - @last_call)
        @sleeper.call(wait) if wait.positive?
      end
      @last_call = @clock.call
      Http.get_json("#{API}#{path}", params)
    end
  end
end
