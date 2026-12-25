require 'numo/narray'

module Elc
  # Slope from an elevation grid, by Horn's (1981) method, as GDAL's
  # gdaldem slope and most GIS do: the east-west and north-south gradients
  # from the eight neighbours, weighted 1-2-1.
  #
  # The grid is in degrees, so a cell's width in metres shrinks with the
  # cosine of its latitude; a degree is taken as 111,320 m (on the equator,
  # and along a meridian to within 1%). A neighbour without elevation
  # (outside the area, off the grid, or none in the layer) counts as level
  # with the cell.
  #
  # Worked out only at the cells asked for, by looking their neighbours up,
  # so memory grows with the area, not with the whole rectangular grid.
  module Terrain
    METRES_PER_DEGREE = 111_320.0

    module_function

    # @param elevation [Numo::SFloat] metres, one per grid cell, NaN for none
    # @param grid [Grid]
    # @param cells [Numo::Int64] the cells wanted (grid indices)
    # @return [Numo::DFloat] degrees, one per cell wanted, NaN where it has no elevation
    def slope(elevation, grid, cells)
      at = ->(dr, dc) { neighbour(elevation, grid, cells, dr, dc) }
      rows = cells / grid.width
      lats = (grid.y0 - ((Numo::DFloat.cast(rows) + 0.5) * grid.cell)) * Math::PI / 180
      dx = Numo::NMath.cos(lats) * grid.cell * METRES_PER_DEGREE
      dy = grid.cell * METRES_PER_DEGREE
      east = (at.call(-1, 1) + (2 * at.call(0, 1)) + at.call(1, 1)) -
             (at.call(-1, -1) + (2 * at.call(0, -1)) + at.call(1, -1))
      south = (at.call(1, -1) + (2 * at.call(1, 0)) + at.call(1, 1)) -
              (at.call(-1, -1) + (2 * at.call(-1, 0)) + at.call(-1, 1))
      gradient = Numo::NMath.sqrt(((east / (8 * dx))**2) + ((south / (8 * dy))**2))
      Numo::NMath.atan(gradient) * 180 / Math::PI
    end

    # The elevation of each cell's neighbour at (row + dr, col + dc): the
    # cell's own where that neighbour is off the grid or has none.
    def neighbour(elevation, grid, cells, dr, dc)
      centre = Numo::DFloat.cast(elevation[cells])
      rows = (cells / grid.width) + dr
      cols = (cells % grid.width) + dc
      inside = rows.ge(0) & rows.lt(grid.height) & cols.ge(0) & cols.lt(grid.width)
      out = centre.dup
      found = inside.where
      out[found] = elevation[(rows[found] * grid.width) + cols[found]] if found.size.positive?
      missing = out.isnan
      out[missing] = centre[missing]
      out
    end
  end
end
