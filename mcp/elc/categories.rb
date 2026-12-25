require 'numo/narray'

module Elc
  # ELC categories: the combinations of climate, terrain and soil clusters
  # that occur, numbered as CAPFITOGEN numbers them (ELCmapas.R): each
  # cell's code is its three cluster numbers written one after the other
  # (bioclimatic, geophysical, edaphic: "213"), and the codes that occur,
  # sorted, are numbered 1, 2, 3... A cell missing a cluster gets none (0).
  module Categories
    module_function

    # @param clusters [Hash{String => Numo::Int64}] per component (Variables::COMPONENTS
    #   order), each cell's cluster (1-9), 0 for none
    # @return [Array(Numo::Int64, Array<Hash>)] each cell's category (0 for none),
    #   and the categories: {'category', 'code', 'climate', 'terrain', 'soil', 'cells'}
    def number(clusters)
      climate, terrain, soil = Variables::COMPONENTS.map { |c| clusters.fetch(c) }
      complete = climate.gt(0) & terrain.gt(0) & soil.gt(0)
      code = (climate * 100) + (terrain * 10) + soil
      codes = code[complete.where].to_a.uniq.sort
      lookup = codes.each_with_index.to_h { |c, i| [c, i + 1] }
      category = Numo::Int64.zeros(code.size)
      category[complete.where] = Numo::Int64.cast(code[complete.where].to_a.map { |c| lookup[c] })
      counts = category.to_a.tally
      table = codes.map do |c|
        { 'category' => lookup[c], 'code' => c.to_s, 'climate' => c / 100, 'terrain' => (c / 10) % 10,
          'soil' => c % 10, 'cells' => counts[lookup[c]] }
      end
      [category, table]
    end

    # Mean, min and max of each variable in each category (or cluster),
    # rounded: the legend.
    # @param groups [Numo::Int64] each cell's group, 0 for none
    # @param values [Hash{String => Numo::DFloat}] variable name => each cell's value (NaN for none)
    # @return [Hash{Integer => Hash{String => Hash}}] group => variable => {'mean', 'min', 'max'}
    def describe(groups, values)
      groups.to_a.uniq.reject(&:zero?).sort.to_h do |g|
        cells = groups.eq(g).where
        [g, values.transform_values { |v| summary(v[cells]) }]
      end
    end

    def summary(values)
      known = values[~values.isnan]
      return { 'mean' => nil, 'min' => nil, 'max' => nil } if known.empty?

      { 'mean' => known.mean.round(2), 'min' => known.min.round(2), 'max' => known.max.round(2) }
    end
  end
end
