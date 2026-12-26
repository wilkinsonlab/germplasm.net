require 'fileutils'
require 'json'

module Mcp
  # The file that keeps SnapshotCache's index across restarts (found
  # 2026-12-25: every redeploy forgot the snapshots, so a repeat of
  # elc_map {} made the default map again, minutes of server time).
  module SnapshotFile
    NAME = 'snapshot-index.json'.freeze

    module_function

    # SNAPSHOT_INDEX (a file), or snapshot-index.json in the cache folder
    # (MAP_LAYERS_CACHE, the volume that already keeps the map layers); nil
    # (memory only) without either.
    def path
      explicit = ENV.fetch('SNAPSHOT_INDEX', '').strip
      return explicit unless explicit.empty?

      folder = ENV.fetch('MAP_LAYERS_CACHE', '').strip
      folder.empty? ? nil : File.join(folder, NAME)
    end

    # The file's entries ({key, data, made_at, at, window}); none when it is
    # missing or unreadable (a damaged file costs only new snapshots, never
    # a failed call).
    def read(path)
      return [] unless File.file?(path)

      entries = JSON.parse(File.read(path, encoding: 'UTF-8'))['entries']
      entries.is_a?(Array) ? entries.select { |e| e.is_a?(Hash) && e['key'].is_a?(String) } : []
    rescue JSON::ParserError, SystemCallError, NoMethodError => e
      warn "[snapshots] #{path} not read (#{e.class}); starting with no snapshots"
      []
    end

    # Writes the index (+entries+: key => {data, made_at, at, window}) to a
    # new file, then renames it, so a crash mid-write never leaves half a
    # file. A failed write is logged, never raised: the answer was made and
    # saved; only its reuse after a restart is lost. One writer: the server
    # is one process (puma without workers), and SnapshotCache holds its
    # mutex. Nothing is written when +path+ is nil.
    def write(path, entries)
      return unless path

      rows = entries.map do |key, e|
        { 'key' => key, 'data' => e[:data], 'made_at' => e[:made_at], 'at' => e[:at].to_f, 'window' => e[:window] }
      end
      FileUtils.mkdir_p(File.dirname(path))
      temporary = "#{path}.#{Process.pid}.tmp"
      File.write(temporary, JSON.generate('entries' => rows), encoding: 'UTF-8')
      File.rename(temporary, path)
    rescue SystemCallError, IOError => e
      warn "[snapshots] #{path} not written (#{e.class}: #{e.message})"
    end
  end
end
