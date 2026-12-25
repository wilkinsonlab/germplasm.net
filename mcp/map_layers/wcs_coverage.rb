require 'uri'
require_relative 'fetcher'
require_relative 'projection'
require_relative 'unsupported'

module MapLayers
  # Asks an OGC Web Coverage Service (2.0) for the part of a grid around the
  # points: DescribeCoverage says the grid's coordinate system, axis names,
  # extent and cell size; GetCoverage then fetches a GeoTIFF of the points'
  # box, in that system, with a cell to spare on each side. Raster reads it.
  module WcsCoverage
    # The largest window asked for, in cells (16-bit cells: 50 MB).
    MAX_CELLS = 25_000_000

    module_function

    # @param within [Array<Float>] the points' box, [min_lon, min_lat, max_lon, max_lat]
    # @return [Array(Projection, Array<Fetcher::Download>)] the grid's
    #   projection, and the DescribeCoverage and GetCoverage answers (only
    #   the first when the points lie outside the coverage)
    # @raise [Unsupported, ArgumentError, Http::Error]
    def fetch(distribution, within, now:)
      coverage = distribution.coverage or
        raise ArgumentError, 'the WCS distribution names no coverage (gnl:coverage)'
      base = distribution.url.to_s.split('?').first
      described = Fetcher.fetch(wcs_url(base, request: 'DescribeCoverage', coverageId: coverage), now: now)
      info = describe(File.read(described.path, encoding: 'UTF-8'))
      projection = Projection.from_epsg(info[:epsg])
      window = window(projection.box(within), info)
      return [projection, [described]] unless window

      [projection, [described, Fetcher.fetch(coverage_url(base, coverage, info, window), now: now)]]
    end

    def wcs_url(base, **query)
      "#{base}?#{URI.encode_www_form({ service: 'WCS', version: '2.0.1' }.merge(query))}"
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
      query = URI.encode_www_form([['service', 'WCS'], ['version', '2.0.1'], ['request', 'GetCoverage'],
                                   ['coverageId', coverage], ['format', 'image/tiff']] +
                                  subsets.map { |s| ['subset', s] })
      "#{base}?#{query}"
    end

    # From a DescribeCoverage answer (WCS 2.0, GML): {epsg:, axes: [[label,
    # :x or :y], ...], bounds: [min_x, min_y, max_x, max_y], cell: [dx, dy]}.
    # @raise [Unsupported] when it does not say what is needed
    def describe(xml)
      envelope = xml[/<gml:Envelope\b[^>]*>/] or raise Unsupported, 'the WCS did not describe the coverage'
      epsg = envelope[%r{srsName="[^"]*EPSG(?:/\d+/|::?)(\d+)"}, 1] or
        raise Unsupported, 'the coverage names no EPSG coordinate system'
      labels = envelope[/axisLabels="([^"]+)"/, 1].to_s.split
      axes = labels.map { |label| [label, axis(label)] }
      raise Unsupported, "the coverage's axes (#{labels.join(', ')}) are not recognised" unless axes.size == 2

      { epsg: Integer(epsg), axes: axes, bounds: bounds(xml, axes), cell: cell_size(xml, axes) }
    end

    # Whether an axis label means x (easting, longitude) or y.
    def axis(label)
      case label.downcase
      when /\A(e|x|easting|long|lon|longitude)\z/ then :x
      when /\A(n|y|northing|lat|latitude)\z/ then :y
      else raise Unsupported, "the coverage axis #{label} is not recognised"
      end
    end

    def bounds(xml, axes)
      lower = xml[%r{<gml:lowerCorner>([^<]+)</gml:lowerCorner>}, 1].to_s.split.map(&:to_f)
      upper = xml[%r{<gml:upperCorner>([^<]+)</gml:upperCorner>}, 1].to_s.split.map(&:to_f)
      raise Unsupported, 'the coverage gives no bounds' unless lower.size == 2 && upper.size == 2

      x = axes.index { |_, which| which == :x }
      y = 1 - x
      [lower[x], lower[y], upper[x], upper[y]]
    end

    # [dx, dy] from the grid's offset vectors (one per axis).
    def cell_size(xml, axes)
      vectors = xml.scan(%r{<gml:offsetVector[^>]*>([^<]+)</gml:offsetVector>}).map { |(v)| v.split.map(&:to_f) }
      raise Unsupported, 'the coverage gives no cell size' unless vectors.size == 2

      sizes = vectors.map { |v| v.map(&:abs).max }
      x = axes.index { |_, which| which == :x }
      [sizes[x], sizes[1 - x]]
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
