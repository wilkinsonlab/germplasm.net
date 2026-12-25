require 'uri'
require_relative 'fetcher'
require_relative 'projection'
require_relative 'unsupported'
require_relative 'wcs_description'

module MapLayers
  # Asks an OGC Web Coverage Service (2.0) for the part of a grid around the
  # points: DescribeCoverage says the grid's coordinate system, axis names,
  # extent and cell size; GetCoverage then fetches a GeoTIFF of the points'
  # box, in that system, with a cell to spare on each side. Raster reads it.
  #
  # A coverage kept in a system this server does not project into (SoilGrids'
  # Homolosine, "EPSG:152160") can still be read when its record says to ask
  # in longitude/latitude (dct:conformsTo EPSG:4326 or 4258): the service then
  # reprojects (the WCS 2.0 CRS extension: subsettingCrs, outputCrs) and
  # resamples to a grid of about its own cell size, or of the size asked for
  # (the scaling extension: scaleSize).
  module WcsCoverage
    # The largest window asked for, in cells (16-bit cells: 50 MB).
    MAX_CELLS = 25_000_000
    LON_LAT = [4326, 4258].freeze
    EPSG = 'http://www.opengis.net/def/crs/EPSG/0/'.freeze
    METRES_PER_DEGREE = 111_320.0

    module_function

    # @param within [Array<Float>] the points' box, [min_lon, min_lat, max_lon, max_lat]
    # @param size [Array(Integer, Integer), nil] [columns, rows] to ask for,
    #   when the coverage is asked for in longitude/latitude (else ignored)
    # @return [Array(Projection, Array<Fetcher::Download>)] the grid's
    #   projection, and the DescribeCoverage and GetCoverage answers (only
    #   the first when the points lie outside the coverage)
    # @raise [Unsupported, ArgumentError, Http::Error]
    def fetch(distribution, within, now:, size: nil)
      coverage = distribution.coverage or
        raise ArgumentError, 'the WCS distribution names no coverage (gnl:coverage)'
      base = distribution.url.to_s
      described = Fetcher.fetch(wcs_url(base, request: 'DescribeCoverage', coverageId: coverage), now: now)
      info = WcsDescription.parse(File.read(described.path, encoding: 'UTF-8'))
      if lon_lat?(distribution, info)
        url = lon_lat_url(base, coverage, info, within, size)
        return [Projection::LonLat, [described, Fetcher.fetch(url, now: now)]]
      end

      projection = Projection.from_epsg(info[:epsg])
      window = window(projection.box(within), info)
      return [projection, [described]] unless window

      [projection, [described, Fetcher.fetch(coverage_url(base, coverage, info, window), now: now)]]
    end

    # Does the record ask for longitude/latitude from a coverage kept in
    # another system?
    def lon_lat?(distribution, info)
      asked = distribution.crs.to_s[%r{EPSG/0/(\d+)\z}, 1]&.to_i
      LON_LAT.include?(asked) && !LON_LAT.include?(info[:epsg])
    end

    # GetCoverage of a longitude/latitude box, reprojected by the service:
    # the box asked for (with a cell to spare around points), at +size+ cells
    # or at about the coverage's own cell size.
    # @raise [Unsupported] when that would be too many cells
    def lon_lat_url(base, coverage, info, within, size)
      cell = degrees(info[:cell].max)
      box = size ? within : [within[0] - cell, within[1] - cell, within[2] + cell, within[3] + cell]
      size ||= [((box[2] - box[0]) / cell).ceil, ((box[3] - box[1]) / cell).ceil]
      if size.reduce(:*) > MAX_CELLS
        raise Unsupported, "the area asked for is #{size.reduce(:*)} cells of the coverage, more than the " \
                           "#{MAX_CELLS} this server fetches at once"
      end
      query = [['request', 'GetCoverage'], ['coverageId', coverage], ['format', 'image/tiff'],
               ['subset', "long(#{box[0].round(8)},#{box[2].round(8)})"],
               ['subset', "lat(#{box[1].round(8)},#{box[3].round(8)})"], ['subsettingCrs', "#{EPSG}4326"],
               ['outputCrs', "#{EPSG}4326"], ['scaleSize', "long(#{size[0]}),lat(#{size[1]})"]]
      address(base, query)
    end

    # A cell size in degrees: metres are converted at the equator's
    # 111,320 m a degree (sizes over 1 are taken to be metres).
    def degrees(size)
      size > 1 ? size / METRES_PER_DEGREE : size
    end

    def wcs_url(base, **query)
      address(base, query.map { |name, value| [name.to_s, value] })
    end

    # The service's address with a request's parameters. Parameters of the
    # endpoint's own are kept (MapServer's map=/map/silt.map names the
    # service), except the WCS ones the request sets.
    WCS_PARAMETERS = %w[service version request coverageid format subset subsettingcrs outputcrs scalesize].freeze

    def address(base, query)
      endpoint, own = base.split('?', 2)
      kept = URI.decode_www_form(own.to_s).reject { |name, _| WCS_PARAMETERS.include?(name.downcase) }
      "#{endpoint}?#{URI.encode_www_form(kept + [%w[service WCS], %w[version 2.0.1]] + query)}"
    end

    # The GetCoverage request for a window, [min_x, min_y, max_x, max_y], in
    # the coverage's system. Each axis is named as the coverage names it
    # ("E N", "Long Lat", "Lat Long"...), so the axis-order trap of
    # EPSG:4326 cannot bite: the box's x goes to the axis called x.
    def coverage_url(base, coverage, info, window)
      subsets = info[:axes].map do |label, which|
        low, high = which == :x ? [window[0], window[2]] : [window[1], window[3]]
        "#{label}(#{low.round(8)},#{high.round(8)})"
      end
      address(base, [['request', 'GetCoverage'], ['coverageId', coverage], ['format', 'image/tiff']] +
                    subsets.map { |s| ['subset', s] })
    end

    # The points' box (in the coverage's system) clipped to the coverage,
    # widened by a cell on each side; nil when they do not meet.
    # @raise [Unsupported] when the window would be too big to fetch
    def window(box, info)
      return unless box

      dx, dy = info[:cell]
      min_x, min_y, max_x, max_y = info[:bounds]
      clipped = [[box[0] - dx, min_x].max, [box[1] - dy, min_y].max, [box[2] + dx, max_x].min,
                 [box[3] + dy, max_y].min]
      return if clipped[0] >= clipped[2] || clipped[1] >= clipped[3]

      cells = ((clipped[2] - clipped[0]) / dx) * ((clipped[3] - clipped[1]) / dy)
      if cells > MAX_CELLS
        raise Unsupported, "the points are spread over #{cells.round} cells of the coverage, more than the " \
                           "#{MAX_CELLS} this server fetches at once"
      end
      clipped
    end
  end
end
