require 'geotiff'
require 'tempfile'
require 'time'
require_relative '../core/saved_result'
require_relative 'clustering'
require_relative 'variables'

module Elc
  # An ELC map as a tool answer, and its public files: the map itself
  # (<key>.tif, a GeoTIFF of category numbers, 0 for none), the legend
  # (<key>.csv, one row per category), the complete answer (<key>.json) and
  # a nanopublication saying how it was made and from which sources.
  class Publication
    LEGEND_SHOWN = 30 # categories in the answer to the model; all are in the files
    METHOD = 'Ecogeographic land characterization (ELC) map, made as CAPFITOGEN3\'s ELCmapas tool makes it ' \
             'with its default method, kmeansbic (Parra-Quijano et al. 2012; ELCmapas.R): the area\'s cells are ' \
             'clustered three times, on climate, terrain and soil variables. For each component: each variable ' \
             'standardised; principal components keeping 75% of the variance; k-means (10 starts) for 2 to ' \
             'max_clusters clusters; the number of clusters by BIC with adegenet\'s goodfit rule. A cell\'s ' \
             'category is its combination of the three clusters. Unlike CAPFITOGEN, the k-means fits use a random ' \
             "sample of #{Clustering::SAMPLE} cells and every cell then goes to its nearest centre; checked against " \
             'adegenet on all cells of the Spanish map (same numbers of clusters; adjusted Rand index 0.95-0.99). ' \
             'Each layer is read from its publisher at the cells\' centres.'.freeze

    def initialize(made, started:, finished:)
      @made = made
      @started = started
      @finished = finished
    end

    # The complete answer (saved), without the files' links.
    def answer
      { 'kind' => 'elc_map', 'summary' => summary, 'legend' => @made.legend, 'clusters' => clusters,
        'sources' => sources, 'notes' => @made.notes,
        'how_to_use' => 'Give files.key as the layer of assign_units: each point gets its ELC category as its unit. ' \
                        'Then unit_coverage compares two point sets by category, as for any other layer.' }
    end

    # What the model gets: the answer with the legend shortened (see
    # LEGEND_SHOWN) and without the per-cluster tables.
    def bounded(full)
      legend = full['legend'].first(LEGEND_SHOWN).map do |row|
        row.except('variables').merge('means' => row['variables'].transform_values { |v| v['mean'] })
      end
      full.except('clusters').merge('legend' => legend, 'legend_total' => full['legend'].size,
                                    'legend_not_shown' => [full['legend'].size - LEGEND_SHOWN, 0].max)
    end

    # Saves the four files; nil without an LDP, {'error'} if saving failed.
    def save(full)
      Mcp::SavedResult.save(title: "ELC map of #{area_name}", method: METHOD, started: @started, finished: @finished,
                            derived_from: input_urls, used: used, rights: rights, csv_name: 'legend_csv',
                            header: legend_header, rows: legend_rows, answer: full,
                            extra_files: [{ link: 'map_geotiff', extension: 'tif', body: geotiff,
                                            content_type: 'image/tiff',
                                            title: 'the map (GeoTIFF of category numbers, 0 for none)' }])
    end

    def summary
      grid = @made.grid
      { 'area' => { 'layer' => @made.area.layer.iri, 'title' => @made.area.layer.title,
                    'units' => @made.area.units.map { |u| u['label'] }, 'cells' => @made.cells },
        'grid' => grid.to_h, 'categories' => @made.legend.size,
        'cells_with_category' => @made.legend.sum { |row| row['cells'] },
        'components' => @made.components.transform_values do |c|
          { 'variables' => c[:variables], 'clusters' => c[:k], 'bic' => c[:bic],
            'components_kept' => c[:components_kept], 'variance_kept' => c[:variance_kept],
            'cells_clustered' => c[:cells_clustered], 'sample' => c[:sample] }
        end,
        'settings' => { 'method' => 'CAPFITOGEN3 ELCmapas kmeansbic', 'max_clusters' => @made.max_clusters,
                        'seed' => @made.seed, 'sample' => Clustering::SAMPLE, 'starts' => Clustering::STARTS,
                        'percent_variance' => Clustering::PERCENT_VARIANCE },
        'made' => { 'started' => @started.utc.iso8601, 'finished' => @finished.utc.iso8601 } }
    end

    # Per component, each cluster's variables: mean, min and max.
    def clusters
      @made.components.transform_values { |c| c[:legend].transform_keys(&:to_s) }
    end

    # Every map read, with whom to acknowledge.
    def sources
      area = @made.area
      [source(area.layer, area.distribution, area.downloads, 'area')] +
        @made.inputs.map { |layer, read| source(layer, read.distribution, read.downloads, 'variable') }
    end

    def source(layer, distribution, downloads, role)
      { 'role' => role, 'layer' => layer.iri, 'title' => layer.title,
        'publisher' => layer.publisher_name || layer.publisher, 'license' => distribution.license || layer.license,
        'distribution' => distribution.title || distribution.iri, 'files' => downloads.map(&:url),
        'retrieved' => downloads.map(&:retrieved).compact.min }.compact
    end

    def area_name
      layer = @made.area.layer.title
      units = @made.area.units.size
      "#{layer} (#{units} unit#{'s' unless units == 1})"
    end

    def input_urls
      ([@made.area] + @made.inputs.map(&:last)).flat_map { |read| read.downloads.map(&:url) }
    end

    def used
      [@made.area.layer.iri] + @made.inputs.map { |layer, _| layer.iri } + input_urls
    end

    def rights
      list = sources.map { |s| "#{s['title']} (#{s['publisher']}; #{s['license'] || 'licence not stated'})" }.uniq
      "Made by Germplasm.NET's elc_map from these maps, read from their publishers: #{list.join('; ')}. " \
        'Acknowledge each as its licence asks; the layer records give the citations.'
    end

    def legend_header
      names = variable_names
      %w[category code climate_cluster terrain_cluster soil_cluster cells] +
        names.flat_map { |n| %W[#{n}_mean #{n}_min #{n}_max] }
    end

    def legend_rows
      names = variable_names
      @made.legend.map do |row|
        stats = row['variables']
        [row['category'], row['code'], row['climate'], row['terrain'], row['soil'], row['cells']] +
          names.flat_map { |n| stats[n].values_at('mean', 'min', 'max') }
      end
    end

    def variable_names
      Variables::COMPONENTS.flat_map { |c| @made.components[c][:variables].map { |v| v['name'] } }
    end

    # The map as GeoTIFF bytes: one byte a cell when there are fewer than
    # 256 categories.
    def geotiff
      grid = @made.grid
      type = @made.legend.size < 256 ? :uint8 : :uint16
      Tempfile.create(['elc', '.tif']) do |file|
        Geotiff.write(file.path, @made.categories.to_a, width: grid.width, height: grid.height,
                                                        origin: [grid.x0, grid.y0], cell_size: [grid.cell, grid.cell],
                                                        epsg: 4326, type: type, nodata: 0)
        File.binread(file.path)
      end
    end
  end
end
