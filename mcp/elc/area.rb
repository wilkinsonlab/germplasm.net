require 'numo/narray'
require_relative '../map_layers/geometry'
require_relative '../map_layers/projection'
require_relative '../map_layers/reader'
require_relative '../map_layers/unsupported'

module Elc
  # The area an ELC map covers: chosen units of a map layer (by default
  # Spain's provinces from geoBoundaries, less the Canaries, Ceuta and
  # Melilla: the Peninsula and the Balearics, as the published Spanish ELC
  # maps of 2012 and 2019), and which grid cells lie in them.
  #
  # geoBoundaries (data from INE, open with attribution) rather than GADM,
  # whose licence restricts redistribution: the map we publish is cut to
  # these outlines.
  module Area
    DEFAULT_LAYER = 'https://germplasm-net.github.io/germplasm-net-map-layers/fdp/catalogs/catalog.ttl#geoboundaries-esp-adm2'.freeze
    DEFAULT_EXCLUDE = ['Palmas, Las', 'Santa Cruz de Tenerife', 'Ceuta', 'Melilla'].freeze
    WORLD = [-180.0, -90.0, 180.0, 90.0].freeze
    OUTLINES = %i[geojson shapefile wfs].freeze
    UNITS_LISTED = 60 # in the error for a unit name not found (a municipality layer has thousands)

    # +units+: [{'unit', 'label'}] chosen; +features+: their outlines
    # (longitude/latitude); +bbox+: around them all; +downloads+, +notes+;
    # +distribution+ read.
    Chosen = Struct.new(:layer, :distribution, :units, :features, :bbox, :downloads, :notes, keyword_init: true)

    module_function

    # @param include [Array<String>] units to keep (ids or names); empty: all but +exclude+
    # @param exclude [Array<String>] units to leave out (ids or names)
    # @return [Chosen]
    # @raise [ArgumentError] for a name that is not a unit of the layer
    def choose(layer, include: [], exclude: [], now: Time.now)
      distribution = layer.all_distributions.find { |d| OUTLINES.include?(d.kind) } or
        raise ArgumentError, "#{layer.title} has no outlines this server can read (it must give units, e.g. provinces)"
      result = MapLayers::Reader.read(distribution, within: WORLD, now: now)
      if result.parts.any? { |part| part.projection != MapLayers::Projection::LonLat }
        raise MapLayers::Unsupported, "#{layer.title} is not in longitude/latitude, which an ELC area must be (for now)"
      end

      chosen = pick(result.features, distribution, include, exclude)
      Chosen.new(layer: layer, distribution: distribution, units: chosen.map { |f| distribution.unit_of(f.properties) },
                 features: chosen, bbox: bbox(chosen), downloads: result.downloads, notes: result.notes)
    end

    def pick(features, distribution, include, exclude)
      check_names(include + exclude, features, distribution)
      named = ->(names, f) { named?(distribution, names, f) }
      kept = include.empty? ? features : features.select { |f| named.call(include, f) }
      chosen = kept.reject { |f| named.call(exclude, f) }
      raise ArgumentError, 'no unit of the layer is left to make the map of' if chosen.empty?

      chosen
    end

    # Is the feature one of these units (by identifier or name, case ignored)?
    def named?(distribution, names, feature)
      own = distribution.unit_of(feature.properties).values.map { |v| v.to_s.downcase }
      names.any? { |n| own.include?(n.downcase) }
    end

    # @raise [ArgumentError] for names that are not units, listing the units
    #   there are (the first UNITS_LISTED)
    def check_names(names, features, distribution)
      unknown = names.reject { |n| features.any? { |f| named?(distribution, [n], f) } }
      return if unknown.empty?

      known = features.map { |f| distribution.unit_of(f.properties)['label'] }.uniq.sort
      listed = known.first(UNITS_LISTED).join('; ')
      listed += " and #{known.size - UNITS_LISTED} more" if known.size > UNITS_LISTED
      raise ArgumentError, "#{unknown.join(', ')}: not a unit of this layer. Its units are: #{listed}"
    end

    def bbox(features)
      boxes = features.map(&:bbox)
      [boxes.map { |b| b[0] }.min, boxes.map { |b| b[1] }.min, boxes.map { |b| b[2] }.max, boxes.map { |b| b[3] }.max]
    end

    # 1 for each grid cell whose centre lies in one of the features, else 0.
    #
    # Each feature is filled row by row (a scanline fill): where each edge
    # of its rings crosses the row of cell centres, then, with the crossings
    # sorted, the cells between the first and second, the third and fourth,
    # ... The even-odd rule, as Geometry.contains? uses for points, so
    # islands and holes come out right; but every edge is visited once,
    # instead of once per cell (1.7 million cells for Spain at 1 km).
    # @return [Numo::UInt8] one per grid cell
    def mask(features, grid)
      out = Numo::UInt8.zeros(grid.size)
      features.each do |feature|
        crossings(feature, grid).each do |row, xs|
          xs.sort.each_slice(2) { |a, b| fill(out, grid, row, a, b) if b }
        end
      end
      out
    end

    # {row => [x where an edge crosses that row's centre line, ...]}. An
    # edge from y1 to y2 crosses the rows whose centre y is in [low, high),
    # the same half-open rule as Geometry.crosses?.
    def crossings(feature, grid)
      found = Hash.new { |hash, row| hash[row] = [] }
      feature.rings.each do |ring|
        j = ring.size - 2
        (0...ring.size).step(2) do |i|
          edge(found, grid, ring[i], ring[i + 1], ring[j], ring[j + 1]) unless ring[i + 1] == ring[j + 1]
          j = i
        end
      end
      found
    end

    def edge(found, grid, x1, y1, x2, y2)
      low, high = [y1, y2].minmax
      first = [(((grid.y0 - high) / grid.cell) - 0.5).floor + 1, 0].max
      last = [(((grid.y0 - low) / grid.cell) - 0.5).floor, grid.height - 1].min
      (first..last).each do |row|
        y = grid.lat(row)
        found[row] << (x1 + ((y - y1) * (x2 - x1) / (y2 - y1)))
      end
    end

    # The cells of a row whose centre x is in [a, b).
    def fill(out, grid, row, a, b)
      first = [(((a - grid.x0) / grid.cell) - 0.5).ceil, 0].max
      last = [(((b - grid.x0) / grid.cell) - 0.5).ceil - 1, grid.width - 1].min
      return if last < first

      start = row * grid.width
      out[(start + first)..(start + last)] = 1
    end
  end
end
