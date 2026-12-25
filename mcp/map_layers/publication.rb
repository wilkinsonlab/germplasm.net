require 'csv'
require 'digest'
require 'json'
require 'securerandom'
require_relative '../core/ldp_store'
require_relative '../core/nanopub'

module MapLayers
  # Saves one assign_units result in the LDP as three public files sharing
  # one random key, as collection_timing does:
  # - <key>.csv: one row per point and unit (a point in no unit has one row
  #   with an empty unit; a point in two overlapping units has two rows);
  # - <key>.json: the tool's answer;
  # - <key>.trig: a nanopublication. Its assertion describes the two files
  #   (with their SHA-256) and says they derive from the layer. Its
  #   provenance names the exact copy of the publisher's map that was used
  #   (address, when retrieved, the publisher's Last-Modified and ETag,
  #   whether an older copy stood in), the layer's licence and publisher:
  #   the acknowledgement owed to the map's makers. Each copy says which
  #   distribution it is a copy of, and each distribution which layer it
  #   belongs to, so a citation can be read for every file even when a
  #   parent layer's parts brought several.
  class Publication
    CSV_COLUMNS = %w[id latitude longitude unit label].freeze
    METHOD = 'Each point was placed in every unit whose outline contains it (even-odd point-in-polygon test, ' \
             'over all the rings of a unit), using the publisher\'s own map data, by the Germplasm.NET MCP ' \
             'server\'s assign_units tool.'.freeze
    GRID_METHOD = 'Each point was given the value of the grid cell that contains it, read from the publisher\'s ' \
                  'own grid (GeoTIFF, directly or through its WCS) after converting the point into the grid\'s ' \
                  'coordinate system, by the Germplasm.NET MCP server\'s assign_units tool.'.freeze

    attr_reader :key

    # @param points_url [String, nil] the saved CSV the points came from
    #   (PointSet), cited as used and as a source of the results
    def initialize(assignment, key: SecureRandom.uuid, points_url: nil)
      @assignment = assignment
      @key = key
      @points_url = points_url
    end

    # @param answer [Hash] the tool's answer (without these links)
    # @return [Hash] {key:, assignments_csv:, answer_json:, nanopub:}
    def publish(answer)
      csv = to_csv
      json = JSON.pretty_generate(answer)
      urls = { key: @key,
               assignments_csv: LdpStore.put("#{@key}.csv", csv, 'text/csv'),
               answer_json: LdpStore.put("#{@key}.json", json, 'application/json') }
      trig = nanopub(urls, csv, json).to_trig
      urls.merge(nanopub: LdpStore.put("#{@key}.trig", trig, 'application/trig'))
    end

    def to_csv
      values = @assignment.layer.measurement?
      CSV.generate do |csv|
        csv << (values ? CSV_COLUMNS + ['value'] : CSV_COLUMNS)
        @assignment.rows.each do |row|
          units = row['units'].empty? ? [{ 'unit' => nil, 'label' => nil }] : row['units']
          units.each do |u|
            line = [row['id'], row['latitude'], row['longitude'], u['unit'], u['label']]
            csv << (values ? line << row['value'] : line)
          end
        end
      end
    end

    # @return [Nanopub]
    def nanopub(urls, csv, json)
      pub = Nanopub.new(LdpStore.url_for("#{@key}.trig"))
      layer = Nanopub.iri(@assignment.layer.iri)
      describe_file(pub, Nanopub.iri(urls[:assignments_csv]), csv, 'text/csv',
                    "#{@assignment.points.size} points placed in #{@assignment.layer.title}")
      describe_file(pub, Nanopub.iri(urls[:answer_json]), json, 'application/json',
                    "Units of #{@assignment.layer.title} with their point counts")
      pub.assertion(pub.sub('assertion'), prov(:wasDerivedFrom), layer)
      provenance(pub, layer)
      pub.stamp(@assignment.finished)
      pub.pubinfo(pub.this, dct(:rights), rights)
      pub
    end

    private

    def dct(name) = Nanopub.iri("#{Nanopub::DCT}#{name}")
    def prov(name) = Nanopub.iri("#{Nanopub::PROV}#{name}")
    def rdf(name) = Nanopub.iri("#{Nanopub::RDF}#{name}")
    def rdfs(name) = Nanopub.iri("#{Nanopub::RDFS}#{name}")

    def describe_file(pub, url, body, format, title)
      pub.assertion(url, rdf(:type), Nanopub.iri("#{Nanopub::DCAT}Distribution"))
      pub.assertion(url, dct(:format), format)
      pub.assertion(url, dct(:identifier), "sha256:#{Digest::SHA256.hexdigest(body)}")
      pub.assertion(url, dct(:title), title)
      pub.assertion(url, prov(:wasDerivedFrom), Nanopub.iri(@assignment.layer.iri))
      pub.assertion(url, prov(:wasDerivedFrom), Nanopub.iri(@points_url)) if @points_url
    end

    def provenance(pub, layer)
      activity = pub.sub('assignment')
      pub.provenance(pub.sub('assertion'), prov(:wasGeneratedBy), activity)
      pub.provenance(activity, rdf(:type), prov(:Activity))
      pub.provenance(activity, prov(:startedAtTime), Nanopub.date_time(@assignment.started))
      pub.provenance(activity, prov(:endedAtTime), Nanopub.date_time(@assignment.finished))
      pub.provenance(activity, prov(:wasAssociatedWith), Nanopub::AGENT)
      pub.provenance(activity, dct(:description), grid? ? GRID_METHOD : METHOD)
      pub.provenance(activity, prov(:used), Nanopub.iri(@points_url)) if @points_url
      describe_layer(pub, layer, @assignment.layer)
      copies = 0
      @assignment.sources.each do |source|
        distribution = describe_source(pub, activity, layer, source)
        source.downloads.each { |download| describe_copy(pub, activity, download, copies += 1, distribution) }
      end
    end

    # The distribution read, and the part it belongs to (for a parent layer).
    def describe_source(pub, activity, layer, source)
      distribution = Nanopub.iri(source.distribution.iri)
      part = Nanopub.iri(source.layer.iri)
      unless source.layer.equal?(@assignment.layer)
        describe_layer(pub, part, source.layer)
        pub.provenance(part, dct(:isPartOf), layer)
      end
      pub.provenance(activity, prov(:used), distribution)
      pub.provenance(distribution, dct(:isPartOf), part)
      distribution
    end

    def describe_layer(pub, iri, found)
      pub.provenance(iri, dct(:title), found.title) if found.title
      pub.provenance(iri, dct(:license), Nanopub.iri(found.license)) if found.license
      pub.provenance(iri, dct(:publisher), Nanopub.iri(found.publisher)) if found.publisher
      pub.provenance(Nanopub.iri(found.publisher), rdfs(:label), found.publisher_name) if found.publisher_name
      pub.provenance(iri, dct(:source), Nanopub.iri(found.source)) if found.source
    end

    # The copy of the publisher's file (or WFS answer) that was used.
    def describe_copy(pub, activity, download, number, distribution)
      copy = pub.sub("copy-#{number}")
      pub.provenance(activity, prov(:used), copy)
      pub.provenance(copy, rdf(:type), prov(:Entity))
      pub.provenance(copy, prov(:wasDerivedFrom), distribution)
      pub.provenance(copy, prov(:hadPrimarySource), Nanopub.iri(download.url))
      pub.provenance(copy, prov(:generatedAtTime), Nanopub.date_time(Time.parse(download.retrieved)))
      pub.provenance(copy, dct(:modified), "#{download.last_modified} (publisher's Last-Modified)") \
        if download.last_modified
      pub.provenance(copy, dct(:identifier), "ETag #{download.etag}") if download.etag
      return unless download.stale

      pub.provenance(copy, rdfs(:comment), "The publisher could not be reached (#{download.problem}); this copy, " \
                                           "retrieved #{download.retrieved}, was used.")
    end

    # Read from a grid (a raster distribution) rather than outlines?
    def grid?
      @assignment.sources.any? { |source| source.distribution.raster? }
    end

    def rights
      found = @assignment.layer
      by = found.publisher_name || found.publisher || 'its publisher'
      what = found.measurement? ? 'values' : 'units'
      "The #{what} come from \"#{found.title}\" by #{by}#{", licence #{found.license}" if found.license}. " \
        'Acknowledge them when you use these results.'
    end
  end
end
