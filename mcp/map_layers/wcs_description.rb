require_relative 'unsupported'

module MapLayers
  # What a Web Coverage Service (2.0) says of a coverage in its
  # DescribeCoverage answer (GML): its coordinate system, axis names, extent
  # and cell size. WcsCoverage uses it to ask for the right window.
  module WcsDescription
    module_function

    # From a DescribeCoverage answer (WCS 2.0, GML): {epsg:, axes: [[label,
    # :x or :y], ...], bounds: [min_x, min_y, max_x, max_y], cell: [dx, dy]}.
    # @raise [Unsupported] when it does not say what is needed
    def parse(xml)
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
  end
end
