require 'cgi'
require_relative 'chart'

module GermplasmBankUtilities
  # Draws a {Chart} payload as SVG: one panel per area, a row per source,
  # a cell per month.
  #
  # Colours: one sequential hue per kind of evidence (orange = seed,
  # blue = flowering/presence), the dataviz skill's reference
  # categorical slots 1-2 (#257de0/#f47230 light, #338ced/#e76624 dark),
  # which its palette documents as validated together. Each row is
  # shaded relative to its own busiest month: rows differ in size by
  # orders of magnitude and the question is *when*, not how many.
  module ChartSvg
    # Layout (px).
    WIDTH = 760
    LABEL_W = 236
    CELL_W = 36
    CELL_H = 20
    GAP = 2
    N_X = LABEL_W + (12 * (CELL_W + GAP)) + 10
    HEADER_H = 64
    LEGEND_H = 64

    module_function

    # @param data [Hash] from {Chart.decode}
    # @return [String] an SVG document
    def render(data)
      top = HEADER_H
      body = data[:areas].map do |area|
        panel = area_svg(area, top)
        top += area_height(area)
        panel
      end.join
      svg_document(data, body, top + 8, top + 8 + LEGEND_H)
    end

    def area_height(area)
      visible = Chart::ROWS.count { |key, _, _| area[:rows][key] }
      34 + (visible * (CELL_H + GAP)) + 18
    end

    def area_svg(area, top)
      out = %(<g transform="translate(0,#{top})">)
      title_class, prefix = area[:wider] ? ['area wider', 'Wider area for comparison: '] : ['area', '']
      out << %(<text class="#{title_class}" x="16" y="16">#{CGI.escapeHTML(prefix + area[:label])}</text>)
      Chart::MONTHS.each_with_index do |month, i|
        out << %(<text class="month" x="#{cell_x(i) + (CELL_W / 2)}" y="30">#{month}</text>)
      end
      out << %(<text class="month" x="#{N_X}" y="30" text-anchor="start">n</text>)
      row_y = 36
      Chart::ROWS.each do |key, label, kind|
        row = area[:rows][key]
        next unless row

        out << row_svg(label, kind, row, row_y)
        row_y += CELL_H + GAP
      end
      out << '</g>'
    end

    def row_svg(label, kind, row, top)
      out = %(<text class="label" x="#{LABEL_W - 10}" y="#{top + 14}" text-anchor="end">)
      out << %(#{CGI.escapeHTML(label)}</text>)
      peak = row[:months].max.to_f
      row[:months].each_with_index do |count, i|
        tip = "#{label}, #{Chart::MONTHS[i]}: #{count} record#{'s' unless count == 1}"
        shade = count.zero? ? 'class="cell zero"' : %(class="cell #{kind}" fill-opacity="#{opacity(count, peak)}")
        out << (%(<rect #{shade} x="#{cell_x(i)}" y="#{top}" width="#{CELL_W}" height="#{CELL_H}" rx="3">) +
               %(<title>#{CGI.escapeHTML(tip)}</title></rect>))
      end
      out << %(<text class="n" x="#{N_X}" y="#{top + 14}">#{row[:n]}</text>)
    end

    def cell_x(month_index)
      LABEL_W + (month_index * (CELL_W + GAP))
    end

    # Never fully transparent, so a month with one record is visible.
    def opacity(count, peak)
      (0.18 + (0.82 * count / peak)).round(3)
    end

    def swatches(kind, top)
      [0.18, 0.45, 0.72, 1.0].each_with_index.map do |shade, i|
        %(<rect class="#{kind}" x="#{16 + (i * 16)}" y="#{top}" width="14" height="12" rx="2" ) +
          %(fill-opacity="#{shade}"/>)
      end.join
    end

    def svg_document(data, body, legend_y, height)
      <<~SVG
        <svg xmlns="http://www.w3.org/2000/svg" width="#{WIDTH}" height="#{height}" viewBox="0 0 #{WIDTH} #{height}" role="img" aria-labelledby="t d">
        <title id="t">When to collect #{CGI.escapeHTML(data[:species])}</title>
        <desc id="d">Records per calendar month (all years pooled) by source and area. Orange rows are seed evidence, blue rows flowering or presence; darker means more records relative to that row's busiest month.</desc>
        <style>
          svg { --surface:#ffffff; --ink:#191919; --ink2:#666666; --zero:#f0f0f0; --seed:#f47230; --flower:#257de0;
                font-family: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; }
          @media (prefers-color-scheme: dark) {
            svg { --surface:#191919; --ink:#efefef; --ink2:#9c9c9c; --zero:#262626; --seed:#e76624; --flower:#338ced; }
          }
          .bg { fill: var(--surface); }
          .title { fill: var(--ink); font-size: 18px; font-weight: 600; }
          .sub, .month, .n, .legend { fill: var(--ink2); font-size: 11px; }
          .month { text-anchor: middle; }
          .area { fill: var(--ink); font-size: 14px; font-weight: 600; }
          .area.wider { fill: var(--ink2); font-weight: 500; }
          .label { fill: var(--ink); font-size: 12px; }
          .zero { fill: var(--zero); }
          .seed { fill: var(--seed); }
          .flower { fill: var(--flower); }
          rect.cell:hover { stroke: var(--ink); stroke-width: 1.5; }
        </style>
        <rect class="bg" width="100%" height="100%"/>
        <text class="title" x="16" y="28">When to collect #{CGI.escapeHTML(data[:species])}</text>
        <text class="sub" x="16" y="48">Records per calendar month, all years pooled. Hover a cell for its count. Generated #{CGI.escapeHTML(data[:generated])}.</text>
        #{body}
        #{legend_svg(legend_y)}
        </svg>
      SVG
    end

    def legend_svg(top)
      <<~SVG
        <g>
        #{swatches(:seed, top)}<text class="legend" x="84" y="#{top + 10}">Seed evidence: bank collections, seed samples, fruit sightings</text>
        #{swatches(:flower, top + 18)}<text class="legend" x="84" y="#{top + 28}">Flowering / presence: flower sightings, observations, herbarium specimens</text>
        <rect class="zero" x="16" y="#{top + 36}" width="14" height="12" rx="2"/><text class="legend" x="36" y="#{top + 46}">No records that month. Shade is relative to each row's busiest month; n = records with a known month.</text>
        </g>
      SVG
    end
  end
end
