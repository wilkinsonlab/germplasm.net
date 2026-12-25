require 'cgi'

module Maps
  # A map page's places as waypoints for the field, in GPX (GPS devices,
  # most phone apps) and KML (Google Earth, Google My Maps, OsmAnd...):
  # - each gap, at a representative wild occurrence;
  # - every bank accession;
  # - the wild occurrences in gap units (in an assign_units map, every point).
  # Covered units' occurrences are left out: they are not where to collect.
  module FieldExport
    module_function

    # @param data [Hash] MapData.build
    # @return [Array<Hash>] {name, description, lat, lon, kind}
    def waypoints(data)
      units = data['units'].to_h { |u| [u['unit'], u] }
      gap_of = ->(point) { point['units'].filter_map { |u| units[u]&.dig('gap') }.min }
      centres(data) + accessions(data, units) + occurrences(data, units, gap_of)
    end

    # Each gap at its representative occurrence (MapData: the one nearest the
    # mean position of the gap's occurrences, so inside the unit).
    def centres(data)
      data['units'].select { |u| u['gap'] && u['representative'] }.sort_by { |u| u['gap'] }.map do |u|
        r = u['representative']
        { 'name' => "Gap #{u['gap']}", 'kind' => 'gap',
          'description' => "#{u['label']}: #{u['occurrences']} wild occurrences, no accession. This point is GBIF " \
                           "occurrence #{r['id']}, the one nearest the middle of the gap's occurrences.",
          'lat' => r['latitude'], 'lon' => r['longitude'] }
      end
    end

    def accessions(data, units)
      Array(data.dig('points', 'accessions')).map do |p|
        written = "Coordinates as the bank wrote them: #{p['as_written']}" if p['as_written']
        { 'name' => "Accession #{p['id']}#{" (#{p['bank']})" if p['bank']}", 'kind' => 'accession',
          'description' => [unit_text(p, units), written].compact.join('. '), 'lat' => p['lat'], 'lon' => p['lon'] }
      end
    end

    def occurrences(data, units, gap_of)
      every = data['kind'] != 'unit_coverage'
      Array(data.dig('points', 'occurrences')).filter_map do |p|
        gap = gap_of.call(p)
        next unless gap || every

        { 'name' => "#{"Gap #{gap}: " if gap}GBIF #{p['id']}", 'kind' => 'occurrence',
          'description' => [unit_text(p, units), p['year'] && "Year #{p['year']}",
                            p['coordinate_uncertainty_m'] && "Uncertainty #{p['coordinate_uncertainty_m']} m",
                            "https://www.gbif.org/occurrence/#{p['id']}"].compact.join('. '),
          'lat' => p['lat'], 'lon' => p['lon'] }
      end
    end

    def unit_text(point, units)
      labels = point['units'].map { |u| units[u]&.dig('label') || u }
      labels.empty? ? 'In no unit' : labels.join('; ')
    end

    def gpx(data)
      points = waypoints(data).map do |w|
        %(  <wpt lat="#{w['lat']}" lon="#{w['lon']}"><name>#{x(w['name'])}</name>) +
          %(<desc>#{x(w['description'])}</desc><type>#{w['kind']}</type></wpt>)
      end
      <<~GPX
        <?xml version="1.0" encoding="UTF-8"?>
        <gpx version="1.1" creator="Germplasm.NET MCP server" xmlns="http://www.topografix.com/GPX/1/1">
          <metadata><name>#{x(data['title'])}</name><desc>#{x(source_text(data))}</desc></metadata>
        #{points.join("\n")}
        </gpx>
      GPX
    end

    def kml(data)
      folders = waypoints(data).group_by { |w| w['kind'] }.map do |kind, list|
        marks = list.map do |w|
          "      <Placemark><name>#{x(w['name'])}</name><description>#{x(w['description'])}</description>" \
            "<styleUrl>##{kind}</styleUrl><Point><coordinates>#{w['lon']},#{w['lat']}</coordinates></Point></Placemark>"
        end
        "    <Folder><name>#{FOLDERS[kind]}</name>\n#{marks.join("\n")}\n    </Folder>"
      end
      <<~KML
        <?xml version="1.0" encoding="UTF-8"?>
        <kml xmlns="http://www.opengis.net/kml/2.2">
          <Document>
            <name>#{x(data['title'])}</name>
            <description>#{x(source_text(data))}</description>
        #{STYLES}
        #{folders.join("\n")}
          </Document>
        </kml>
      KML
    end

    FOLDERS = { 'gap' => 'Gaps', 'accession' => 'Bank accessions',
                'occurrence' => 'Wild occurrences' }.freeze
    STYLES = <<~XML.gsub(/^/, '    ').chomp.freeze
      <Style id="gap"><IconStyle><color>ff2827d6</color><scale>1.2</scale></IconStyle></Style>
      <Style id="accession"><IconStyle><color>ffb4771f</color></IconStyle></Style>
      <Style id="occurrence"><IconStyle><color>ff7f7f7f</color><scale>0.6</scale></IconStyle></Style>
    XML

    def source_text(data)
      "Units: #{data.dig('layer', 'title')}. Made from the saved results under key #{data['key']} " \
        '(their nanopublications say the sources to acknowledge).'
    end

    def x(text)
      CGI.escapeHTML(text.to_s)
    end
  end
end
