require 'numo/narray'
require_relative '../map_layers/raster'
require_relative '../map_layers/reader'
require_relative '../map_layers/unsupported'

module Elc
  # Reads a measurement layer onto an ELC grid: the value at every cell's
  # centre (nearest cell of the layer's own grid), NaN where there is none.
  #
  # The layer's area is fetched once (MapLayers::Raster: a WCS GetCoverage
  # of the grid's box, at the grid's size when the service reprojects, or a
  # GeoTIFF read in parts over HTTP), then read in bands of rows.
  module GridReader
    BAND = 64 # rows read at a time

    # +values+: Numo::SFloat, one per grid cell; +downloads+: what was
    # fetched (MapLayers::Fetcher::Download); +notes+; +distribution+ read.
    Read = Struct.new(:values, :downloads, :notes, :distribution, keyword_init: true) # rubocop:disable Lint/StructNewOverride -- a grid's values; Struct#values is never used on it

    module_function

    # @param layer [MapLayers::Layer] a measurement layer
    # @param grid [Grid]
    # @return [Read]
    # @raise [ArgumentError] when no distribution could be read (the reasons joined)
    def read(layer, grid, now: Time.now)
      raise ArgumentError, "#{layer.title} gives units, not values" unless layer.measurement?

      failures = []
      rasters(layer).each do |distribution|
        return read_distribution(layer, distribution, grid, now)
      rescue MapLayers::Unsupported, ArgumentError, Http::Error => e
        failures << "#{distribution.title || distribution.iri}: #{e.message}"
      end
      raise ArgumentError, "#{layer.title} could not be read (#{failures.join('; ')})" if failures.any?

      raise ArgumentError, "#{layer.title} has no raster distribution this server can read"
    end

    def rasters(layer)
      layer.all_distributions.select(&:raster?)
    end

    def read_distribution(layer, distribution, grid, now)
      parts, downloads, notes = MapLayers::Raster.read(distribution, grid.bbox, now: now,
                                                                                size: [grid.width, grid.height])
      raise ArgumentError, "the area lies outside #{layer.title}" if parts.empty?

      Read.new(values: sample(parts.first, grid), downloads: downloads,
               notes: notes + MapLayers::Reader.stale_notes(downloads), distribution: distribution)
    end

    # Every cell's value, band by band; the raster is closed after.
    def sample(part, grid)
      out = Numo::SFloat.new(grid.size).fill(Float::NAN)
      lons = (0...grid.width).map { |col| grid.lon(col) }
      (0...grid.height).step(BAND) do |top|
        rows = top...[top + BAND, grid.height].min
        out[(rows.begin * grid.width)...(rows.end * grid.width)] = band(part, grid, rows, lons)
      end
      out
    ensure
      part.raster.close
    end

    # One band's values, row by row, NaN for none.
    def band(part, grid, rows, lons)
      cells = Array.new(rows.size * grid.width, Float::NAN)
      xy = []
      at = []
      rows.each_with_index do |row, r|
        lat = grid.lat(row)
        lons.each_with_index do |lon, col|
          point = part.projection.forward(lon, lat) or next
          xy << point
          at << ((r * grid.width) + col)
        end
      end
      MapLayers::Raster.read_values(part, xy).each_with_index { |v, i| cells[at[i]] = v.to_f unless v.nil? }
      Numo::SFloat.cast(cells)
    end
  end
end
