require_relative '../core/ldp_store'
require_relative '../core/saved_result'
require_relative 'window'

module Maps
  # What a map page needs of an ELC map: which part of its grid to draw
  # (UnitImage makes the picture), and every category's label and values,
  # for a click on any cell.
  module ElcView
    KEY_FILE = %r{/(\h{8}-\h{4}-\h{4}-\h{4}-\h{12})\.json\z}

    module_function

    # The key of an ELC map, when the layer is one (its saved answer's URL).
    def key_of(layer_iri)
      found = layer_iri.to_s[KEY_FILE, 1]
      found if found && layer_iri == LdpStore.url_for("#{found}.json")
    end

    def label(row)
      %w[climate terrain soil].map { |c| "#{c} #{row[c]}" }.join(', ')
    end

    # The part to draw (around the points, or all of it), as the page takes it:
    # {elc_key, png, bounds: [[south, west], [north, east]], width, height, cells, categories, variables};
    # nil if the answer has no grid.
    def raster(elc_key, points, answer = nil)
      answer ||= Mcp::SavedResult.load(elc_key, 'key').first
      grid = Window.grid_of(answer) or return
      window = Window.around(grid, points.map { |p| [p['lon'], p['lat']] })
      { 'elc_key' => elc_key, 'png' => 'units.png', 'bounds' => window.leaflet_bounds,
        'width' => window.image_width, 'height' => window.image_height,
        'cells' => [window.first_col, window.last_col, window.first_row, window.last_row],
        'categories' => categories(answer), 'variables' => variables(answer) }
    end

    # {category => {label, values: {variable => {mean, min, max}}}}
    def categories(answer)
      Array(answer['legend']).to_h do |row|
        [row['category'].to_s, { 'label' => label(row), 'values' => values(row) }.compact]
      end
    end

    # The saved answer has mean, min and max; the answer a tool returned has only means.
    def values(row)
      return row['variables'] if row['variables'].is_a?(Hash)

      row['means']&.transform_values { |mean| { 'mean' => mean } }
    end

    # {name => {label, unit}} of the variables behind the categories' values.
    def variables(answer)
      components = answer.dig('summary', 'components')
      return {} unless components.is_a?(Hash)

      components.values.flat_map { |c| Array(c['variables']) }
                .to_h { |v| [v['name'], { 'label' => v['label'], 'unit' => v['unit'] }] }
    end
  end
end
