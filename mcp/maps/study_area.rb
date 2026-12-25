require_relative '../map_layers/catalog'
require_relative '../map_layers/geojson'
require_relative '../map_layers/reader'
require_relative '../map_layers/selection'

module Maps
  # The outline of the area where the wild occurrences were searched, for a
  # map page: GBIF was asked for occurrences in GADM areas (a region, a
  # province...), so the same areas are read from GADM's own file, found in
  # the map-layer catalogue as any layer is. The page outlines them and fades
  # the rest: a unit's status says nothing about places nobody searched.
  #
  # Only GADM areas can be outlined (occurrence_points' areas are GADM ids);
  # without a GADM layer for the country in the catalogue, or if GADM cannot
  # be reached, there is no outline and the page says so.
  module StudyArea
    # Outline detail kept, in degrees (about 300 m): plenty for a map, and a
    # small answer.
    TOLERANCE = 0.003
    GADM_FILE = /gadm41_([A-Z]{3})_(\d)\.json\z/

    module_function

    # @param points_answer [Hash] the saved occurrence_points answer
    # @param within [Array<Float>, nil] the points' box, to read only the areas near them
    # @return [Hash, nil] {'title', 'areas' => [names], 'source' => {title, publisher, license, file},
    #   'parts' => [{'name', 'rings' => [[[lat, lon], ...], ...]}]}; nil when there is none to draw
    def of(points_answer, within: nil)
      gids = gadm_ids(points_answer)
      return if gids.empty?

      country = gids.map { |g| g[/\A[A-Z]{3}/] }.uniq
      return unless country.size == 1

      layer, distribution, level = gadm_layer(country.first, gids.map { |g| level_of(g) }.max)
      return unless distribution

      outline(gids, layer, distribution, level, within)
    rescue MapLayers::Unsupported, ArgumentError, Http::Error => e
      warn "[maps] no study-area outline: #{e.class}: #{e.message}"
      nil
    end

    # The GADM ids occurrence_points searched, e.g. ["ESP.8_1", "ESP.4_1"].
    def gadm_ids(points_answer)
      Array(points_answer.is_a?(Hash) && points_answer.dig('summary', 'areas')).filter_map do |area|
        filter = area['filter']
        filter[1].to_s if filter.is_a?(Array) && filter[0] == 'gadmGid'
      end
    end

    # "ESP" 0, "ESP.8_1" 1, "ESP.8.1_1" 2...
    def level_of(gid)
      gid.split('_').first.count('.')
    end

    # A catalogue layer with GADM's GeoJSON file for the country, at the
    # finest needed level or the next finer one (a region is drawn from its
    # provinces, which also show the provinces' borders).
    # @return [Array(Layer, Distribution, Integer), nil]
    def gadm_layer(country, level)
      found = MapLayers::Catalog.all.flat_map do |layer|
        layer.distributions.filter_map do |d|
          file_level = gadm_level(d, country)
          [layer, d, file_level] if file_level && file_level >= level
        end
      end
      found.min_by(&:last)
    end

    # The level of GADM's GeoJSON file for the country, nil for any other distribution.
    def gadm_level(distribution, country)
      m = distribution.download_url.to_s.match(GADM_FILE)
      m[2].to_i if m && m[1] == country && distribution.kind == :geojson
    end

    def outline(gids, layer, distribution, level, within)
      chosen = features(distribution, level, within).select do |f|
        gids.any? { |g| f.properties["GID_#{level_of(g)}"] == g }
      end
      return if chosen.empty?

      { 'title' => 'Where the wild occurrences were searched', 'source' => source(layer, distribution),
        'parts' => chosen.map do |f|
          { 'name' => f.properties["NAME_#{level}"], 'rings' => f.rings.filter_map { |r| simplified(r) } }
        end }
    end

    # GADM's areas near the points, with the ids of every level above.
    def features(distribution, level, within)
      keep = (0..level).map { |n| "GID_#{n}" } + ["NAME_#{level}"]
      selection = MapLayers::Selection.new(keep: keep, within: within)
      MapLayers::Reader.geojson_files(distribution, Time.now).flat_map do |_, path|
        MapLayers::GeoJson.features(File.read(path), selection)
      end
    end

    def source(layer, distribution)
      { 'title' => layer.title, 'publisher' => layer.publisher_name || layer.publisher,
        'license' => layer.license, 'file' => distribution.download_url.to_s }
    end

    # A ring ([x0, y0, x1, y1, ...], longitude first) as [[lat, lon], ...],
    # simplified (Douglas-Peucker); nil if too small to see.
    def simplified(ring)
      points = ring.each_slice(2).to_a
      return if points.size < 4

      kept = douglas_peucker(points, TOLERANCE)
      return if kept.size < 4

      kept.map { |lon, lat| [lat.round(5), lon.round(5)] }
    end

    def douglas_peucker(points, tolerance)
      keep = Array.new(points.size, false)
      keep[0] = keep[-1] = true
      stack = [[0, points.size - 1]]
      until stack.empty?
        first, last = stack.pop
        index, distance = farthest(points, first, last)
        next unless distance > tolerance

        keep[index] = true
        stack.push([first, index], [index, last])
      end
      points.select.with_index { |_, i| keep[i] }
    end

    # The point between first and last farthest from the line joining them.
    def farthest(points, first, last)
      (ax, ay), (bx, by) = points[first], points[last]
      dx = bx - ax
      dy = by - ay
      length = Math.hypot(dx, dy)
      best = [nil, -1.0]
      ((first + 1)...last).each do |i|
        px, py = points[i]
        d = length.zero? ? Math.hypot(px - ax, py - ay) : ((dy * px) - (dx * py) + (bx * ay) - (by * ax)).abs / length
        best = [i, d] if d > best[1]
      end
      best
    end
  end
end
