require_relative 'fetcher'
require_relative 'geojson'
require_relative 'projection'
require_relative 'raster'
require_relative 'shapefile'
require_relative 'unsupported'
require_relative 'wfs'

module MapLayers
  # Reads the units of one distribution near some points, whatever its kind,
  # and says which publisher's files were used.
  module Reader
    # +parts+: the units, as one Part per file read (a distribution may pack
    # several shapefiles, each in its own coordinate system); +downloads+:
    # every file or request fetched (Fetcher::Download), for the
    # acknowledgements; +notes+: anything the user should know (an old copy
    # used, axes swapped...).
    Result = Struct.new(:parts, :downloads, :notes, keyword_init: true) do
      # Every unit of every part (for small layers and tests: a shapefile's
      # units are read again from disk each time this is called).
      def features
        parts.flat_map { |part| part.features.to_a }
      end
    end

    # Units in one coordinate system: +projection+ puts points into it
    # (Projection::LonLat or a TransverseMercator); +features+ is any
    # Enumerable of Feature, read lazily for a shapefile. A raster's part
    # is a Raster::Part instead (a grid, not features).
    Part = Struct.new(:projection, :features)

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
      when :shapefile then shapefile(distribution, within, now)
      when :wcs, :geotiff then raster(distribution, within, now)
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
      Result.new(parts: [Part.new(Projection::LonLat, features)], downloads: downloads, notes: stale_notes(downloads))
    end

    # Each packaged .shp, with its .dbf and .prj (and .cpg, if any) from the
    # same zip. Each file is read in its own coordinate system, lazily.
    def shapefile(distribution, within, now)
      raise Unsupported, 'shapefiles must come zipped, with their .dbf and .prj' unless distribution.zipped?
      if distribution.packaged_files.empty?
        raise ArgumentError, 'the zipped distribution names no file to read (gnl:packagedFile)'
      end

      download = nil
      parts = distribution.packaged_files.map do |name|
        download, shp = Fetcher.member(distribution.download_url, name, now: now)
        shapefile_part(distribution, shp, name, within, now)
      end
      Result.new(parts: parts, downloads: [download], notes: stale_notes([download]))
    end

    def shapefile_part(distribution, shp, name, within, now)
      sibling = lambda do |extension|
        Fetcher.member(distribution.download_url, name.sub(/\.shp\z/i, extension), now: now)[1]
      end
      dbf = sibling.call('.dbf')
      projection = Projection.from_wkt(File.read(sibling.call('.prj'), encoding: 'UTF-8'))
      cpg = begin
        File.read(sibling.call('.cpg'), encoding: 'UTF-8')
      rescue ArgumentError
        nil # no .cpg in the zip
      end
      box = projection.box(within)
      return Part.new(projection, []) unless box # no part of the points' area can be in this file

      Part.new(projection, Shapefile.new(shp, dbf, distribution.selection(within: box),
                                         encoding: Shapefile.encoding(cpg, dbf)))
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
      Result.new(parts: [Part.new(Projection::LonLat, features)], downloads: [download],
                 notes: notes + stale_notes([download]))
    end

    def raster(distribution, within, now)
      parts, downloads, notes = Raster.read(distribution, within, now: now)
      Result.new(parts: parts, downloads: downloads, notes: notes + stale_notes(downloads))
    end

    def stale_notes(downloads)
      downloads.select(&:stale).map do |d|
        "#{URI(d.url).host} could not be reached (#{d.problem}); its copy from #{d.retrieved} was used."
      end
    end
  end
end
