require 'digest'
require 'fileutils'
require 'json'
require 'time'
require 'tmpdir'
require_relative '../core/http_download'
require_relative 'zip_reader'

module MapLayers
  # Brings publishers' map files to this server's disk, and keeps them
  # there. Map layers are pulled from the publisher's own address (they are
  # not shipped with this server), but some are 100 MB and more, so:
  #
  # - The first use downloads the file to a disk cache, streamed in chunks,
  #   never whole in memory. Disk, not RAM: memory is the scarce resource.
  # - For REVALIDATE_HOURS after that, the cached copy is used as it is.
  # - After that, the publisher is asked "changed since?" (If-None-Match /
  #   If-Modified-Since). "304 Not Modified" costs almost nothing; a new
  #   version replaces the old one.
  # - If the publisher is down and we have a copy, the copy is used and
  #   the answer says so (Download#stale), so a flaky server does not stop
  #   the analysis but nobody is misled about which version was used.
  # - Zip members are extracted once and reused until the zip changes.
  #
  # Settings (environment):
  # - MAP_LAYERS_CACHE: the cache folder (default: germplasm-net-layers in
  #   the system's temporary folder). Mount a volume here to keep the cache
  #   across container restarts.
  # - MAP_LAYERS_REVALIDATE_HOURS: default 24.
  # - MAP_LAYERS_MAX_MB: the largest file accepted, default 500.
  module Fetcher
    # Which version of the publisher's file we used: the facts the
    # nanopub acknowledges.
    # - retrieved: when this copy was downloaded;
    # - last_modified, etag: what the publisher said about this version;
    # - stale: the publisher could not be reached and an older copy was
    #   used; +problem+ says why.
    Download = Struct.new(:url, :path, :retrieved, :last_modified, :etag, :stale, :problem, keyword_init: true)

    TIMEOUT = 120

    module_function

    def cache_dir
      ENV.fetch('MAP_LAYERS_CACHE', '').strip.then { |d| d.empty? ? File.join(Dir.tmpdir, 'germplasm-net-layers') : d }
    end

    def revalidate_after
      Float(ENV.fetch('MAP_LAYERS_REVALIDATE_HOURS', '24')) * 3600
    end

    def max_bytes
      Integer(ENV.fetch('MAP_LAYERS_MAX_MB', '500')) * 1_000_000
    end

    # @return [Download] the file, on disk
    # @raise [Http::Error] if it cannot be had and there is no copy
    def fetch(url, now: Time.now)
      path = cached_path(url)
      meta = read_meta(path)
      return described(meta, path) if meta && now - Time.parse(meta['checked']) < revalidate_after

      refresh(url, path, meta, now)
    rescue Http::Error => e
      raise unless meta

      described(meta, path, problem: e.message)
    end

    # One member of a zip, e.g. a shapefile's .shp, extracted to disk.
    # @param name [String] the member's name, or the end of its path
    # @return [Array(Download, String)] the zip's download and the member's path
    # @raise [ArgumentError] if the zip has no such member
    def member(url, name, now: Time.now)
      download = fetch(url, now: now)
      zip = ZipReader.new(download.path)
      entry = zip.find(name)
      raise ArgumentError, "#{name} is not in #{url} (it has: #{zip.entries.map(&:name).join(', ')})" unless entry

      out = File.join("#{download.path}.d", entry.name.tr('/', '_'))
      unless File.exist?(out) && File.mtime(out) >= File.mtime(download.path)
        FileUtils.mkdir_p(File.dirname(out))
        zip.extract(entry, out)
      end
      [download, out]
    end

    # Downloads, or confirms the copy is current.
    def refresh(url, path, meta, now)
      FileUtils.mkdir_p(cache_dir)
      response = Http.download(url, to: path, headers: conditional(meta), max_bytes: max_bytes, timeout: TIMEOUT)
      unchanged = response.is_a?(Net::HTTPNotModified)
      meta = {
        'url' => url, 'checked' => now.utc.iso8601,
        'retrieved' => unchanged ? meta['retrieved'] : now.utc.iso8601,
        'last_modified' => response['Last-Modified'] || (meta && meta['last_modified']),
        'etag' => response['ETag'] || (meta && meta['etag'])
      }
      File.write("#{path}.json", JSON.pretty_generate(meta))
      described(meta, path)
    end

    def conditional(meta)
      return {} unless meta

      { 'If-None-Match' => meta['etag'], 'If-Modified-Since' => meta['last_modified'] }.compact
    end

    def described(meta, path, problem: nil)
      Download.new(url: meta['url'], path: path, retrieved: meta['retrieved'], last_modified: meta['last_modified'],
                   etag: meta['etag'], stale: !problem.nil?, problem: problem)
    end

    # The copy's metadata, or nil when there is no complete copy.
    def read_meta(path)
      return unless File.exist?(path) && File.exist?("#{path}.json")

      JSON.parse(File.read("#{path}.json"))
    rescue JSON::ParserError
      nil
    end

    # A short hash of the URL keeps file names safe and unique; the
    # extension is kept so a person looking in the folder can tell what
    # each file is.
    def cached_path(url)
      extension = File.extname(URI(url).path)[0, 8]
      File.join(cache_dir, "#{Digest::SHA256.hexdigest(url)[0, 24]}#{extension}")
    end
  end
end
