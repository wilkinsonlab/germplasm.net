require 'chunky_png'
require_relative '../elc/saved_map'
require_relative '../map_layers/raster'

module Maps
  # An ELC map's categories as a PNG for a map page, in Web Mercator rows
  # (see Window). Each pixel carries its category, not a colour:
  # red * 256 + green is the category, and a transparent pixel has none. The
  # page colours the picture itself (by gap status, or highlighting one unit)
  # and reads a clicked cell's category from it, with no call back here.
  module UnitImage
    module_function

    # @param elc_key [String] the key of a saved ELC map (<key>.tif in the LDP)
    # @param window [Window]
    # @return [String] the PNG
    # @raise [Http::Error, ArgumentError, MapLayers::Unsupported] if the map cannot be read
    def png(elc_key, window)
      # As assign_units reads it: in parts, or (our LDP ignores Range requests when asked for identity)
      # downloaded whole to the cache, once.
      parts, = MapLayers::Raster.read(Elc::SavedMap.layer(elc_key).distributions.first, nil)
      raster = parts.first.raster
      check(raster, window)
      ChunkyPNG::Image.from_rgba_stream(window.image_width, window.image_height, rgba(raster, window))
                      .to_blob(:fast_rgba)
    ensure
      raster&.close
    end

    def check(raster, window)
      return if raster.width == window.grid.width && raster.height == window.grid.height

      raise ArgumentError, "the saved map is #{raster.width} x #{raster.height} cells, but its answer says " \
                           "#{window.grid.width} x #{window.grid.height}"
    end

    # The picture's bytes, four per pixel, row by row from the top.
    def rgba(raster, window)
      lines = {}
      transparent = "\0\0\0\0".b
      window.source_rows.map do |row|
        lines[row] ||= begin
          cells = raster.row(row)[window.first_col..window.last_col]
          cells.map { |c| pixel(c, transparent) * window.scale }.join
        end
      end.join
    end

    # A category's pixel; 0 (and anything not a category) is no data.
    def pixel(value, transparent)
      category = value.to_i
      return transparent unless category.positive? && category < 65_536 && value == category

      [category >> 8, category & 255, 0, 255].pack('C4')
    end
  end
end
