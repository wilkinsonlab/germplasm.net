require 'json'
require 'time'

module Mcp
  # Answers of tools that SAVE a snapshot (CSV, JSON and a nanopublication in
  # the LDP) are reused for a short time: the same tool with the same
  # arguments within WINDOW seconds returns the snapshot already made,
  # instead of saving a new one.
  #
  # Why (Mark, 2026-12-24): the data change constantly, so every answer is a
  # snapshot, dated by its nanopublication, and users share the snapshot, not
  # the call. But a call can be repeated with nobody asking for a new
  # snapshot: a browser reload, a proxy retry, a link preview fetching a GET
  # address several times. Within the window it really is the same snapshot.
  #
  # Kept in memory, small (RAM is vps80's limit): at most MAX_ENTRIES
  # answers, oldest dropped first. A failed save is never reused, so a retry
  # can succeed. Lost on restart, which only means a new snapshot.
  module SnapshotCache
    WINDOW = 600
    MAX_ENTRIES = 20

    NOTE = 'The data behind this answer change over time: it is a snapshot made at snapshot.made_at, and its ' \
           'saved files and nanopublication record when and from what. To share or cite it, use its key or ' \
           'files, not the address or call that produced it: repeating the call later gives a new snapshot.'.freeze

    @entries = {}
    @mutex = Mutex.new

    module_function

    # The block's answer, labelled as a snapshot made now, and kept when its
    # save worked; or, within WINDOW, the answer already made, labelled as
    # reused (with its original time).
    def fetch(key, now: Time.now)
      cached = @mutex.synchronize { live(key, now) }
      return label(cached[:data], made_at: cached[:made_at], reused: true) if cached

      data = yield
      made_at = now.utc.iso8601
      @mutex.synchronize { store(key, data, made_at, now) } if saved?(data)
      label(data, made_at: made_at, reused: false)
    end

    # The tool's name and its arguments, independent of key order.
    def key_for(tool_name, args)
      JSON.generate([tool_name, canonical(args)])
    end

    # The answer with its snapshot label: when it was made, whether this call
    # reused it, and how to share it.
    def label(data, made_at:, reused:)
      return data unless data.is_a?(Hash)

      data.merge(snapshot: { made_at: made_at, reused: reused, note: NOTE })
    end

    def clear
      @mutex.synchronize { @entries.clear }
    end

    def live(key, now)
      entry = @entries[key]
      return nil unless entry
      return entry if now - entry[:at] < WINDOW

      @entries.delete(key)
      nil
    end

    def store(key, data, made_at, now)
      @entries.delete(key)
      @entries[key] = { data: data, made_at: made_at, at: now }
      @entries.shift while @entries.size > MAX_ENTRIES
    end

    # True when the answer says its files were saved (a key, no error).
    def saved?(data)
      files = stringify(data).values_at('files', 'records').find { |v| v.is_a?(Hash) }
      files.is_a?(Hash) && files['key'] && !files.key?('error')
    end

    def canonical(value)
      case value
      when Hash then value.keys.map(&:to_s).sort.to_h { |k| [k, canonical(value[k] || value[k.to_sym])] }
      when Array then value.map { |v| canonical(v) }
      else value
      end
    end

    def stringify(data) = data.is_a?(Hash) ? JSON.parse(JSON.generate(data)) : {}
  end
end
