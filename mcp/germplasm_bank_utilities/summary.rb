require_relative 'chart'

module GermplasmBankUtilities
  # The quick answer, one sentence per area, worked out here rather than
  # left to the agent: "Albacete: flowering mainly Apr-May (peak May, 54
  # records); bank seed collections mainly Jul-Aug (May-Aug, 14
  # collections, 1995-2010)."
  #
  # Flowering uses iNaturalist observations plus herbarium specimens
  # (flower-tagged photos are a subset of the observations, so they are
  # not added again). Seed uses the banks' collecting dates; without
  # them, GBIF seed samples and iNaturalist fruit tags.
  module Summary
    MAIN_SHARE = 0.5 # a month is "main" if it has at least half the peak
    FEW = 10

    module_function

    # @param area [Hash] {area:, wider:, rows: {key => row}}
    # @return [String]
    def sentence(species, area)
      rows = area[:rows]
      prefix = area[:wider] ? "#{area[:area]} (wider area, for comparison)" : area[:area]
      "#{species} in #{prefix}: #{flowering(rows)}; #{seed(rows)}."
    end

    def flowering(rows)
      months = sum(rows, :inat_observations, :gbif_herbarium)
      return 'no dated flowering records' unless months&.sum&.positive?

      "flowering mainly #{season(months)} (#{count(months, 'record')}#{few(months)})"
    end

    def seed(rows)
      bank = usable(rows[:bank_seed_collections])
      return "FLAIR-GG bank seed collections #{seed_season(bank)}" if bank && bank[:months].sum.positive?

      other = sum(rows, :gbif_seed_samples, :inat_fruiting)
      return 'no dated seed collections or fruit records (seed usually ripens some weeks after flowering)' \
        unless other&.sum&.positive?

      "no FLAIR-GG bank collections dated here; other seed evidence mainly #{season(other)} " \
        "(#{other_evidence(rows).join('; ')}#{few(other)})"
    end

    def seed_season(bank)
      months = bank[:months]
      "mainly #{season(months)} (#{range(months)}, #{count(months, 'collection')}#{years_note(bank[:years])}" \
        "#{few(months)})"
    end

    # "20 GBIF seed samples, all from 2015, likely one trip; 2 iNaturalist fruit photos"
    def other_evidence(rows)
      gbif = with_records(rows[:gbif_seed_samples])
      fruit = with_records(rows[:inat_fruiting])
      [gbif && "#{count(gbif[:months], 'GBIF seed sample')}#{years_note(gbif[:years])}",
       fruit && count(fruit[:months], 'iNaturalist fruit photo')].compact
    end

    def with_records(row)
      row = usable(row)
      row if row && row[:months].sum.positive?
    end

    # A single year usually means a single collecting trip.
    def years_note(years)
      years = Array(years).map(&:to_i).uniq.sort
      return '' if years.empty?
      return ", all from #{years.first}, likely one trip" if years.size == 1

      " in #{years.size} years, #{years.first}-#{years.last}"
    end

    # "Apr-May, peak May"
    def season(months)
      peak = months.max
      main = months.each_index.select { |i| months[i] >= peak * MAIN_SHARE }
      peaks = months.each_index.select { |i| months[i] == peak }.map { |i| Chart::MONTHS[i] }
      "#{span(main.first, main.last)}, peak #{peaks.join('/')}"
    end

    def range(months)
      used = months.each_index.select { |i| months[i].positive? }
      span(used.first, used.last)
    end

    def span(first, last)
      first == last ? Chart::MONTHS[first] : "#{Chart::MONTHS[first]}-#{Chart::MONTHS[last]}"
    end

    def sum(rows, *keys)
      found = keys.filter_map { |k| usable(rows[k]) }
      return nil if found.empty?

      found.map { |r| r[:months] }.transpose.map(&:sum)
    end

    def usable(row)
      row.is_a?(Hash) && row[:months] ? row : nil
    end

    def count(months, noun)
      n = months.sum
      "#{n} #{noun}#{'s' unless n == 1}"
    end

    def few(months)
      months.sum < FEW ? ', few' : ''
    end
  end
end
