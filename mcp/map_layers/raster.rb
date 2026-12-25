require 'geotiff'
require 'time'
require 'uri'
require_relative '../core/http'
require_relative 'fetcher'
require_relative 'projection'
require_relative 'unsupported'
require_relative 'wcs_coverage'

module MapLayers
  # Reads raster layers (grids of values) with our geotiff gem
  # (gems/geotiff, also on RubyGems): from an OGC Web Coverage Service, or
  # from a GeoTIFF file on the publisher's server.
  #
  # Like polygons, rasters are never reprojected: the points are put into
  # the raster's coordinate system (Projection.from_epsg) and each reads the
  # cell it falls in. And like WFS, only the area around the points is
  # fetched:
  # - WCS: GetCoverage for the points' box, in the coverage's own system
  #   (DescribeCoverage says which, and what its axes are called);
  # - a GeoTIFF: read in parts with HTTP Range requests (a 115 MB global
  #   CHELSA file costs a few MB); a server that refuses ranges gets the
  #   whole file downloaded to the cache instead, like a shapefile.
  module Raster
    # A raster, ready to be read: +projection+ puts points into its system;
    # +no_data+ is the distribution's gnl:noDataValue, for files that do not
    # say which value means no data (nil when they do).
    Part = Struct.new(:projection, :raster, :no_data)
    # What a remote GeoTIFF keeps of what it has fetched. Points and grid
    # bands are read in order, so this holds what one band needs with room
    # to spare (vps80 is short of RAM; the gem's default is 256 MB).
    HTTP_CACHE = 64 * 1024 * 1024

    module_function

    # @param within [Array<Float>] the points' box, [min_lon, min_lat, max_lon, max_lat]
    # @param size [Array(Integer, Integer), nil] for a WCS answering in
    #   longitude/latitude: the grid to ask for, [columns, rows] (see WcsCoverage)
    # @return [Array(Array<Part>, Array<Fetcher::Download>, Array<String>)] parts, downloads, notes
    # @raise [Unsupported, ArgumentError, Http::Error]
    def read(distribution, within, now: Time.now, size: nil)
      parts, downloads, notes = case distribution.kind
                                when :wcs then wcs(distribution, within, now, size)
                                when :geotiff then geotiff(distribution, now)
                                else raise Unsupported, "#{distribution.kind} is not a raster"
                                end
      parts.each { |part| part.no_data = distribution.no_data }
      [parts, downloads, notes]
    end

    # ---- WCS 2.0 (see WcsCoverage) ------------------------------------------------------------

    def wcs(distribution, within, now, size = nil)
      projection, downloads = WcsCoverage.fetch(distribution, within, now: now, size: size)
      return [[], downloads, ['The points lie outside the area the coverage covers.']] if downloads.size == 1

      raster = open_file(downloads.last.path, from: distribution.url.to_s)
      [[Part.new(projection, raster)], downloads, []]
    end

    # Each point's cell value (nil outside the grid, or where the publisher
    # left the cell empty), read block by block; the raster is closed after.
    # A remote file is read here, so its failures surface here too.
    # @param points [Array<Assignment::Point>]
    # @return [Array<Float, nil>]
    # @raise [Unsupported, ArgumentError, Http::Error]
    def values(part, points)
      xy = points.map { |point| part.projection.forward(point.longitude, point.latitude) }
      known = xy.each_index.select { |i| xy[i] }
      read = read_values(part, known.map { |i| xy[i] })
      Array.new(points.size).tap { |out| known.each_with_index { |i, k| out[i] = read[k] } }
    ensure
      part.raster.close
    end

    # The values at points already in the raster's system ([[x, y], ...]),
    # nil where there is no data; the raster stays open (for reading a grid
    # in bands, see Elc::GridReader).
    # @raise [Unsupported, ArgumentError, Http::Error]
    def read_values(part, xy)
      read = part.raster.values(xy)
      read.map! { |v| v == part.no_data ? nil : v } if part.no_data
      read
    rescue Geotiff::Unsupported => e
      raise Unsupported, e.message
    rescue Geotiff::Malformed => e
      raise ArgumentError, "the raster is not readable (#{e.message})"
    rescue Geotiff::Error => e
      raise Http::Error.new(e.message, status: e.message[/HTTP (\d{3})/, 1]&.to_i)
    end

    # ---- GeoTIFF files ------------------------------------------------------------------------

    # Read in parts over HTTP; or, packaged in a zip or on a server that
    # refuses Range requests, downloaded whole to the cache.
    def geotiff(distribution, now)
      url = distribution.download_url.to_s
      return packaged(distribution, now) if distribution.zipped?

      remote(url, now)
    rescue Geotiff::Unsupported => e
      raise Unsupported, e.message unless e.message.include?('Range requests')

      fetched = Fetcher.fetch(url, now: now)
      raster = open_file(fetched.path, from: url)
      [[Part.new(projection_of(raster), raster)], [fetched], []]
    end

    def remote(url, now)
      # identity: a byte range must address the file's own bytes. Asked for gzip (Net::HTTP's default), our
      # LDP compresses the answer and applies the range to the compressed stream (found 2026-12-25, on an
      # ELC map saved by elc_map). geotiff 0.2.1 asks for identity itself.
      headers = { 'User-Agent' => Http::USER_AGENT, 'Accept-Encoding' => 'identity' }
      source = Geotiff::Source::Http.new(url, headers: headers,
                                              timeout: Fetcher::TIMEOUT, max_bytes: HTTP_CACHE)
      raster = Geotiff::Raster.new(source)
      download = Fetcher::Download.new(url: url, path: nil, retrieved: now.utc.iso8601,
                                       last_modified: source.last_modified, etag: source.etag, stale: false)
      [[Part.new(projection_of(raster), raster)], [download], []]
    rescue Geotiff::Malformed => e
      raise ArgumentError, "#{URI(url).host} did not send a readable GeoTIFF (#{e.message})"
    rescue Geotiff::Unsupported
      raise
    rescue Geotiff::Error => e
      raise Http::Error.new(e.message, status: e.message[/HTTP (\d{3})/, 1]&.to_i)
    end

    def packaged(distribution, now)
      name = distribution.packaged_files.first or
        raise ArgumentError, 'the zipped distribution names no file to read (gnl:packagedFile)'
      download, path = Fetcher.member(distribution.download_url, name, now: now)
      raster = open_file(path, from: distribution.download_url)
      [[Part.new(projection_of(raster), raster)], [download], []]
    end

    # A GeoTIFF on disk. A WCS that fails often answers with an XML
    # exception report instead: its message is passed on.
    def open_file(path, from:)
      head = File.binread(path, 512).to_s
      if head.lstrip.start_with?('<')
        text = File.read(path, encoding: 'UTF-8')[/<(?:ows:)?ExceptionText>([^<]+)</, 1]
        raise ArgumentError, "#{URI(from).host} answered with an error instead of a map: #{text || 'no reason given'}"
      end
      Geotiff::Raster.new(Geotiff::Source::File.new(path))
    rescue Geotiff::Unsupported => e
      raise Unsupported, e.message
    rescue Geotiff::Malformed => e
      raise ArgumentError, "the file from #{URI(from).host} is not a readable GeoTIFF (#{e.message})"
    end

    def projection_of(raster)
      raise Unsupported, 'the raster names no EPSG coordinate system' unless raster.epsg

      Projection.from_epsg(raster.epsg)
    end
  end
end
