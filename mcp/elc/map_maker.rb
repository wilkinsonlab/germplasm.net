require 'numo/narray'
require_relative 'area'
require_relative 'categories'
require_relative 'clustering'
require_relative 'grid'
require_relative 'grid_reader'
require_relative 'terrain'
require_relative 'variables'

module Elc
  # Makes an ecogeographic land characterization (ELC) map, as CAPFITOGEN3's
  # ELCmapas does (Parra-Quijano et al. 2012): the area's cells are
  # clustered three times, on climate, terrain and soil variables (see
  # Clustering), and each cell's category is its combination of the three
  # clusters (see Categories).
  class MapMaker
    MAX_CLUSTERS = 9 # category codes are one digit per component

    # What was made. +categories+: each grid cell's category (Numo::Int64,
    # 0 outside the area or without data); +legend+: one row per category;
    # +components+: per component, its variables, clusters, BIC and legend;
    # +inputs+: each layer read, with its downloads; +area+: Area::Chosen.
    Made = Struct.new(:grid, :area, :categories, :legend, :components, :inputs, :notes, :cells,
                      :seed, :max_clusters, keyword_init: true)

    # @param find [#call] layer IRI -> MapLayers::Layer or nil (MapLayers::Catalog.find)
    # @param variables [Hash{String => Array<String>}] per component, names or layer IRIs (empty: defaults)
    def initialize(find:, area_layer: Area::DEFAULT_LAYER, include: [], exclude: nil, variables: {},
                   arcsec: 30, max_clusters: 8, seed: 1, now: Time.now)
      @find = find
      @area_layer = area_layer
      @include = include
      default_area = area_layer == Area::DEFAULT_LAYER && include.empty?
      @exclude = exclude.nil? && default_area ? Area::DEFAULT_EXCLUDE : Array(exclude)
      @variables = Variables::COMPONENTS.to_h { |c| [c, Variables.chosen(c, variables[c], find: find)] }
      @arcsec = arcsec
      @max_clusters = max_clusters
      raise ArgumentError, "max_clusters must be 2 to #{MAX_CLUSTERS}" unless max_clusters.between?(2, MAX_CLUSTERS)

      @seed = seed
      @now = now
      @reads = {}
      @notes = []
    end

    # @return [Made]
    def make
      area = choose_area
      grid = Grid.covering(area.bbox, arcsec: @arcsec)
      cells = Area.mask(area.features, grid).eq(1).where
      raise ArgumentError, 'the area has no cells at this resolution' if cells.empty?

      rng = Random.new(@seed)
      components = Variables::COMPONENTS.to_h { |c| [c, component(c, grid, cells, rng)] }
      clusters = components.transform_values { |c| c[:clusters] }
      category, table = Categories.number(clusters)
      kept = components.transform_values { |c| c.except(:clusters, :values) }
      Made.new(grid: grid, area: area, categories: spread(category, cells, grid), cells: cells.size,
               legend: legend(table, category, components), components: kept,
               inputs: @reads.values.map { |read, layer| [layer, read] }, notes: (area.notes + @notes).uniq,
               seed: @seed, max_clusters: @max_clusters)
    end

    private

    def choose_area
      layer = @find.call(@area_layer) or
        raise ArgumentError, "Unknown area layer #{@area_layer}: use a layer that map_layers lists (one with units)."
      Area.choose(layer, include: @include, exclude: @exclude, now: @now)
    end

    # One component: its variables' values at the area's cells, clustered
    # where all of them are known.
    def component(name, grid, cells, rng)
      variables = @variables.fetch(name)
      values = variables.to_h { |v| [v.name, values_of(v, grid, cells)] }
      matrix = Numo::DFloat.cast(values.values.map(&:to_a)).transpose
      complete = (~matrix.isnan).all?(axis: 1).where
      raise ArgumentError, "no cell of the area has every #{name} variable" if complete.empty?

      result = Clustering.run(matrix[complete, true], max_k: @max_clusters, rng: rng)
      clusters = Numo::Int64.zeros(cells.size)
      clusters[complete] = result.labels
      { variables: variables.map(&:to_h), clusters: clusters, values: values, k: result.k,
        bic: result.bic.map { |b| b.round(1) }, components_kept: result.components_kept,
        variance_kept: result.variance_kept.round(1), sample: result.sample, cells_clustered: complete.size,
        legend: Categories.describe(clusters, values) }
    end

    # A variable's value at each of the area's cells (Numo::DFloat, NaN for none).
    def values_of(variable, grid, cells)
      case variable.derived
      when :latitude then Numo::DFloat.cast(cells.to_a.map { |i| grid.lat(i / grid.width) })
      when :longitude then Numo::DFloat.cast(cells.to_a.map { |i| grid.lon(i % grid.width) })
      when :available_water then available_water(grid, cells)
      when :slope then slope(grid, cells)
      else Numo::DFloat.cast(layer_values(variable.layer, grid)[cells])
      end
    end

    # Water content at field capacity less at wilting point.
    def available_water(grid, cells)
      field, wilting = Variables::WATER_LAYERS.map { |iri| layer_values(iri, grid) }
      Numo::DFloat.cast((field - wilting)[cells])
    end

    # Slope from the elevation layer, over the area only (outside it, no
    # elevation: the IGN grid gives 0 for the sea and other countries).
    def slope(grid, cells)
      elevation = Numo::SFloat.new(grid.size).fill(Float::NAN)
      elevation[cells] = layer_values(Variables::ELEVATION, grid)[cells]
      Terrain.slope(elevation, grid, cells)
    end

    # A layer read onto the grid, once per map.
    def layer_values(iri, grid)
      @reads[iri] ||= begin
        layer = @find.call(iri) or raise ArgumentError, "The layer #{iri} is not in the map-layer catalogue."
        [GridReader.read(layer, grid, now: @now), layer]
      end
      read = @reads[iri].first
      @notes.concat(read.notes)
      read.values
    end

    # The categories of the area's cells, placed on the whole grid.
    def spread(category, cells, grid)
      Numo::Int64.zeros(grid.size).tap { |all| all[cells] = category }
    end

    # Each category: its clusters, cells and the mean, min and max of every variable.
    def legend(table, category, components)
      values = components.values.map { |c| c[:values] }.reduce(:merge)
      described = Categories.describe(category, values)
      table.map { |row| row.merge('variables' => described[row['category']]) }
    end
  end
end
