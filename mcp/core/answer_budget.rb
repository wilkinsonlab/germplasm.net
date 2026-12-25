require 'json'

module Mcp
  # How large one tool answer may be. Every answer is read by a language
  # model, and every token of it is paid for and fills the model's context;
  # big data stays in the saved files (CSV, JSON, nanopub), reached by key.
  #
  # The limit (Mark, 2026-12-25) is about 12,000 tokens: the size of the
  # largest answer measured then (iucn_endangerment_status). At about $4 per
  # million input tokens (his estimate for current large models, December
  # 2026), reading one answer costs at most about $0.05; most cost far less.
  #
  # Tokens are estimated from characters: JSON runs at about 3 characters a
  # token (more for plain prose, fewer for numbers and punctuation), so the
  # limit is kept as MAX_CHARS of the answer's JSON.
  module AnswerBudget
    MAX_TOKENS = 12_000
    CHARS_PER_TOKEN = 3
    MAX_CHARS = MAX_TOKENS * CHARS_PER_TOKEN
    # Room left for what is added after a tool answers: the "snapshot" block
    # of a tool that saves files (SnapshotCache, about 500 characters).
    RESERVE = 700

    module_function

    # @return [Integer] characters of +data+ as compact JSON
    def size(data)
      JSON.generate(data).size
    end

    # Whether a tool's own answer fits, leaving RESERVE for what is added
    # after it.
    def fits?(data)
      size(data) <= MAX_CHARS - RESERVE
    end

    # The largest n in 0..max for which the block's answer (built with n
    # rows, say) fits; 0 when even that does not.
    # @yieldparam n [Integer]
    # @yieldreturn [Object] the answer with n of something
    def largest_fitting(max)
      return max if fits?(yield(max))

      low = 0
      high = max - 1
      while low < high
        mid = (low + high + 1) / 2
        fits?(yield(mid)) ? low = mid : high = mid - 1
      end
      low
    end

    # A list answer: as many items as fit, how many there are in all, and a
    # note saying how to reach the rest when some were left out.
    # @param name [String] the list's key, e.g. 'results'
    # @param how_to_see_more [String] e.g. 'use a more specific keyword'
    # @return [Hash] {name => items, 'total', 'shown', 'notes'}
    def list(name, items, how_to_see_more)
      all = { name => items, 'total' => items.size, 'shown' => items.size, 'notes' => [] }
      return all if fits?(all)

      shortened = lambda do |k|
        all.merge(name => items.first(k), 'shown' => k,
                  'notes' => [note("#{items.size - k} of #{items.size}", how_to_see_more)])
      end
      shortened.call(largest_fitting(items.size) { |k| shortened.call(k) })
    end

    # The sentence a shortened answer carries, so the model can tell the user.
    def note(left_out, where)
      "Shortened to stay within about #{MAX_TOKENS} tokens: #{left_out} left out of this answer; #{where}."
    end
  end
end
