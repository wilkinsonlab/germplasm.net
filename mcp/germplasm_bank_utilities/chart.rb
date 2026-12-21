require 'base64'
require 'json'
require 'zlib'

module GermplasmBankUtilities
  # The collection-timing chart: a month-by-source heat strip per area,
  # drawn server-side as SVG so every agent and client gets the same
  # picture (an image, not HTML an agent might paste as source).
  #
  # Stateless: {url} packs the monthly counts into the chart URL itself
  # (JSON, deflated, base64url), and this server's chart route (app.rb)
  # draws them. Links need the server's public address, PUBLIC_URL; without
  # it there is no chart link.
  # Nothing is stored and no source is queried again. The token comes
  # back from the outside world, so {decode} validates every field;
  # {ChartSvg} draws it, XML-escaping all text.
  module Chart
    ROWS = [
      [:bank_seed_collections, 'FLAIR-GG bank collections', :seed],
      [:gbif_seed_samples, 'GBIF seed / living samples', :seed],
      [:inat_fruiting, 'iNaturalist: fruits or seeds', :seed],
      [:inat_flowering, 'iNaturalist: flowers', :flower],
      [:inat_observations, 'iNaturalist: all observations', :flower],
      [:gbif_herbarium, 'GBIF herbarium specimens', :flower],
      [:gbif_other_observations, 'GBIF other observations', :flower]
    ].freeze
    ROW_KEYS = ROWS.map { |key, _, _| key.to_s }.freeze

    MONTHS = %w[Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec].freeze
    MAX_AREAS = 8
    MAX_TOKEN = 6000
    MAX_COUNT = 10_000_000

    PATH = '/charts/collection-timing.svg'.freeze
    STORED_PATH = '/charts/collection-timing/'.freeze
    KEY = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/

    module_function

    # This server's public address, e.g. https://simple-chat.linkeddata.systems
    def base_url
      ENV.fetch('PUBLIC_URL', '').strip.chomp('/')
    end

    def configured?
      !base_url.empty?
    end

    # @param species [String]
    # @param areas [Array<Hash>] {label:, wider: bool, rows: {key => {n:, months:}}}
    # @return [String, nil] the chart URL; nil without PUBLIC_URL
    def url(species:, areas:, generated:)
      return nil unless configured?

      token = Base64.urlsafe_encode64(Zlib::Deflate.deflate(payload(species, areas, generated).to_json),
                                      padding: false)
      "#{base_url}#{PATH}?d=#{token}"
    end

    # The short form, used when the answer is saved in the LDP: an agent
    # copies a 36-character key reliably, but has been seen to garble the
    # ~600 characters of an inline token (Hermes, 2026-12-10).
    def stored_url(key)
      return nil unless configured?

      "#{base_url}#{STORED_PATH}#{key}.svg"
    end

    # @param answer [Hash] a saved collection_timing answer (parsed JSON)
    # @return [Hash] the validated payload, as from {decode}
    # @raise [ArgumentError] if the answer has no usable areas
    def from_answer(answer)
      raise ArgumentError, 'not a collection_timing answer' unless answer.is_a?(Hash) && answer['areas'].is_a?(Array)

      areas = answer['areas'].map do |area|
        rows = area['rows'].to_h.select { |_, row| row.is_a?(Hash) && row['months'].is_a?(Array) }
        { label: area['area'], wider: area['wider'],
          rows: rows.transform_values { |row| { months: row['months'] } } }
      end
      validate(payload(answer['species'], areas, answer.dig('provenance', 'queried')))
    end

    def payload(species, areas, generated)
      {
        's' => species, 'g' => generated,
        'a' => areas.map do |a|
          { 'l' => a[:label], 'w' => a[:wider] ? 1 : 0,
            'r' => a[:rows].to_h { |k, row| [k.to_s, packed(row)] } }
        end
      }
    end

    # n on the chart counts records with a known month, as its legend
    # says (GBIF's own n also includes records without one).
    def packed(row)
      months = row[:months].map(&:to_i)
      [months.sum, *months]
    end

    # @return [Hash] the validated payload
    # @raise [ArgumentError] if the token is not a well-formed chart
    def decode(token)
      raise ArgumentError, 'missing or oversized chart data' if token.to_s.empty? || token.size > MAX_TOKEN

      inflater = Zlib::Inflate.new
      json = inflater.inflate(Base64.urlsafe_decode64(token))
      inflater.close
      raise ArgumentError, 'chart data too large' if json.bytesize > 100_000

      validate(JSON.parse(json))
    rescue Zlib::Error, ArgumentError, JSON::ParserError => e
      raise ArgumentError, "invalid chart data (#{e.class.name.split('::').last})"
    end

    def validate(data)
      raise ArgumentError, 'bad chart' unless data.is_a?(Hash) && data['a'].is_a?(Array)
      raise ArgumentError, 'too many areas' if data['a'].size > MAX_AREAS

      { species: text(data['s'], 100), generated: text(data['g'], 40), areas: data['a'].map { |a| area(a) } }
    end

    def area(area)
      raise ArgumentError, 'bad area' unless area.is_a?(Hash) && area['r'].is_a?(Hash)

      { label: text(area['l'], 90), wider: area['w'] == 1,
        rows: area['r'].slice(*ROW_KEYS).to_h { |key, values| [key.to_sym, counts(values)] } }
    end

    def counts(values)
      valid = values.is_a?(Array) && values.size == 13 && values.all? { |v| count?(v) }
      raise ArgumentError, 'bad counts' unless valid

      { n: values[0], months: values[1..] }
    end

    def count?(value)
      value.is_a?(Integer) && value.between?(0, MAX_COUNT)
    end

    def text(value, max)
      value.to_s[0, max]
    end
  end
end
