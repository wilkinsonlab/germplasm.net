require_relative 'fetcher'
require_relative 'geojson'
require_relative 'wfs'

module MapLayers
  # A distribution this server cannot read (yet): the caller tries the
  # layer's next distribution.
  class Unsupported < StandardError; end

  # Reads the units of one distribution near some points, whatever its kind,
  # and says which publisher's files were used.
  module Reader
    # +features+: the units; +downloads+: every file or request fetched
    # (Fetcher::Download), for the acknowledgements; +notes+: anything the
    # user should know (an old copy used, axes swapped...).
    Result = Struct.new(:features, :downloads, :notes, keyword_init: true)

    # Coordinate systems a GeoJSON file may be in that need no conversion:
    # longitude/latitude on WGS 84 or ETRS89 (the same to within a metre).
    LON_LAT = %w[OGC/1.3/CRS84 EPSG/0/4326 EPSG/0/4258].freeze

    module_function

    # @param within [Array<Float>] the points' box, [min_lon, min_lat, max_lon, max_lat]
    # @return [Result]
    # @raise [Unsupported] for a kind this server cannot read yet
    def read(distribution, within:, now: Time.now)
      case distribution.kind
      when :geojson then geojson(distribution, within, now)
      when :wfs then wfs(distribution, within, now)
      when nil then raise Unsupported, "format not recognised (#{distribution.media_type || 'no media type'})"
      else raise Unsupported, "#{distribution.kind} distributions are not supported yet"
      end
    end

    def geojson(distribution, within, now)
      unless distribution.crs.nil? || LON_LAT.any? { |crs| distribution.crs.end_with?(crs) }
        raise Unsupported, "GeoJSON in #{distribution.crs} is not supported yet"
      end

      selection = distribution.selection(within: within)
      files = geojson_files(distribution, now)
      features = files.flat_map { |_, path| GeoJson.features(File.read(path), selection) }
      downloads = files.map(&:first).uniq(&:url)
      Result.new(features: features, downloads: downloads, notes: stale_notes(downloads))
    end

    # [[download, path], ...]: the file itself, or each packaged file.
    def geojson_files(distribution, now)
      unless distribution.zipped?
        download = Fetcher.fetch(distribution.download_url, now: now)
        return [[download, download.path]]
      end

      if distribution.packaged_files.empty?
        raise ArgumentError, 'the zipped distribution names no file to read (gnl:packagedFile)'
      end

      distribution.packaged_files.map { |name| Fetcher.member(distribution.download_url, name, now: now) }
    end

    def wfs(distribution, within, now)
      features, download, notes = Wfs.features(distribution, within, now: now)
      Result.new(features: features, downloads: [download], notes: notes + stale_notes([download]))
    end

    def stale_notes(downloads)
      downloads.select(&:stale).map do |d|
        "#{URI(d.url).host} could not be reached (#{d.problem}); its copy from #{d.retrieved} was used."
      end
    end
  end
end
