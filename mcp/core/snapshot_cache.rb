require 'json'
require 'time'
require_relative 'snapshot_file'

module Mcp
  # Answers of tools that SAVE a snapshot (CSV, JSON and a nanopublication in
  # the LDP) are reused for a while: the same tool with the same arguments
  # within its window returns the snapshot already made, instead of saving a
  # new one. The window is the tool's (Tool.snapshot_window), DEFAULT_WINDOW
  # unless it says otherwise.
  #
  # Why (Mark, 2026-12-24): the data change constantly, so every answer is a
  # snapshot, dated by its nanopublication, and users share the snapshot, not
  # the call. But a call can be repeated with nobody asking for a new
  # snapshot: a browser reload, a proxy retry, a link preview fetching a GET
  # address several times. The sources we read today (bank collections, GBIF,
  # iNaturalist, published maps) do not change from minute to minute, so a
  # day-old snapshot is still today's answer (Mark: 24 hours). A tool over
  # fast-changing data (IoT, streams) sets a short window, or 0 for none.
  #
  # Kept in memory, small (RAM is vps80's limit): at most MAX_ENTRIES
  # answers, oldest dropped first. A failed save is never reused, so a retry
  # can succeed.
  #
  # Kept across restarts too (found 2026-12-25, done 2026-12-26): every
  # answer kept is also written to a file (#file), read back at the first
  # use after a start, less the answers past their window. Without it, every
  # redeploy forgot the snapshots, and a repeat of elc_map {} made the
  # default map again (minutes of server time, ~450 MB) instead of reusing
  # the one from that morning. The file is small (at most MAX_ENTRIES
  # answers, each under the answer budget) and lives on the cache volume.
  module SnapshotCache
    DEFAULT_WINDOW = 86_400 # seconds: 24 hours
    MAX_ENTRIES = 100

    NOTE = 'The data behind this answer change over time: it is a snapshot made at snapshot.made_at, and its ' \
           'saved files and nanopublication record when and from what. To share or cite it, use its key or ' \
           'files, not the address or call that produced it: repeating the call later gives a new snapshot.'.freeze

    @entries = {}
    @loaded_from = nil
    @mutex = Mutex.new

    module_function

    # The block's answer, labelled as a snapshot made now, and kept when its
    # save worked; or, within +window+ seconds, the answer already made,
    # labelled as reused (with its original time).
    def fetch(key, window: DEFAULT_WINDOW, now: Time.now)
      cached = window.positive? ? @mutex.synchronize { kept(key, window, now) } : nil
      return label(cached[:data], made_at: cached[:made_at], reused: true) if cached

      data = yield
      made_at = now.utc.iso8601
      if window.positive? && saved?(data)
        @mutex.synchronize do
          load(now)
          store(key, data, made_at, now, window)
          SnapshotFile.write(@loaded_from, @entries)
        end
      end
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

    # The answer kept for +key+, if still within +window+ (the file read first, after a start).
    def kept(key, window, now)
      load(now)
      live(key, window, now)
    end

    # Forgets the answers in memory; the next use reads the file again.
    def clear
      @mutex.synchronize do
        @entries.clear
        @loaded_from = nil
      end
    end

    # Reads the file once per start (and again if the file setting changes),
    # less the answers past the window they were kept for. Returns nil.
    def load(now)
      path = SnapshotFile.path
      return if path.nil? || @loaded_from == path

      @loaded_from = path
      SnapshotFile.read(path).each do |entry|
        at = Time.at(entry['at'].to_f)
        next unless now - at < entry['window'].to_i

        @entries[entry['key']] = { data: entry['data'], made_at: entry['made_at'], at: at, window: entry['window'] }
      end
      @entries.shift while @entries.size > MAX_ENTRIES
      nil
    end

    def live(key, window, now)
      entry = @entries[key]
      return nil unless entry
      return entry if now - entry[:at] < window

      @entries.delete(key)
      nil
    end

    # Kept as JSON would read it back, so an answer reused after a restart
    # is the same as one reused before.
    def store(key, data, made_at, now, window)
      @entries.delete(key)
      @entries[key] = { data: stringify(data), made_at: made_at, at: now, window: window }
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
