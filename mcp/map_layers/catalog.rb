require_relative '../core/germplasm_index'
require_relative 'layer'
require_relative 'catalog_queries'

module MapLayers
  # Finds map layers in the Germplasm.NET FDP Index: datasets typed
  # gnl:MapLayer, harvested from Lean FAIR Data Points (the first is
  # https://github.com/Germplasm-NET/germplasm-net-map-layers; the terms are
  # in vocab/map-layers.ttl at this repository's root).
  # Nothing about any particular layer is written in this code: a new layer
  # is a new DCAT record, and appears here once the index has harvested it.
  #
  # Three queries (in catalog_queries.rb): the layers, their distributions,
  # and which layers are parts of another (a map published in pieces, see
  # Layer). The first two return ONE ROW PER PROPERTY VALUE (?p ?o), which
  # Ruby then regroups: a row per layer with one column per property would
  # multiply out every multi-valued property (themes x distributions x ...).
  # Each query binds its subject first (?layer a gnl:MapLayer), so Virtuoso
  # does not scan the whole store for every OPTIONAL.
  module Catalog
    CACHE_SECONDS = 600
    REFRESH_ON_MISS = 60 # seconds: see find
    ROW_LIMIT = 10_000

    module_function

    # Every registered layer, optionally narrowed down. A part is left out
    # when its parent is listed: the parent stands for all its parts.
    # @param covering [Array<Float>, nil] a bounding box the layer must cover
    # @param text [String, nil] words to find in the title, description or
    #   unit kind (case ignored; all must appear)
    # @param theme [String, nil] an INSPIRE theme IRI, or its last part ("au")
    # @return [Array<Layer>]
    def layers(covering: nil, text: nil, theme: nil, now: Time.now)
      found = all(now).select do |layer|
        layer.covers?(covering) && layer.mentions?(text) && layer.in_theme?(theme)
      end
      in_parents = found.flat_map { |layer| layer.parts.map(&:iri) }
      found.reject { |layer| in_parents.include?(layer.iri) }
    end

    # A layer by its IRI. One not in the cache may have been published since
    # it was loaded (a new record appears in the index minutes after it is
    # pushed): the cache is then reloaded and searched again, at most every
    # REFRESH_ON_MISS seconds, so a mistyped IRI cannot make every call
    # query the index. If that reload fails, the cache is kept as it was.
    # @return [Layer, nil]
    def find(iri, now: Time.now)
      found = all(now).find { |layer| layer.iri == iri }
      return found if found || now - @loaded_at < REFRESH_ON_MISS

      reload(now)&.find { |layer| layer.iri == iri }
    end

    def reload(now)
      layers = load
      @layers = layers
      @loaded_at = now
      layers
    rescue Http::Error
      nil
    end

    # All layers, from the index at most every CACHE_SECONDS.
    def all(now = Time.now)
      return @layers if @layers && now - @loaded_at < CACHE_SECONDS

      @layers = load
      @loaded_at = now
      @layers
    end

    def clear_cache
      @layers = nil
    end

    def load
      distributions = distributions_by_layer(GermplasmIndex.select(DISTRIBUTION_QUERY, limit: ROW_LIMIT))
      layers = GermplasmIndex.select(LAYER_QUERY, limit: ROW_LIMIT).group_by { |row| row['layer'] }
      layers = layers.map { |iri, rows| layer(iri, rows, distributions.fetch(iri, [])) }.sort_by { |l| l.title.to_s }
      attach_parts(layers, GermplasmIndex.select(PART_QUERY, limit: ROW_LIMIT))
    end

    def attach_parts(layers, links)
      by_iri = layers.to_h { |layer| [layer.iri, layer] }
      links.each do |link|
        parent = by_iri[link['layer']]
        part = by_iri[link['part']]
        parent.parts << part if parent && part && !parent.parts.include?(part)
      end
      layers
    end

    def layer(iri, rows, distributions)
      first = ->(property) { values(rows, property).first }
      Layer.new(iri: iri, title: first.call("#{DCT}title"), description: first.call("#{DCT}description"),
                unit_kind: first.call("#{GNL}unitKind"), themes: values(rows, "#{DCAT}theme"),
                license: first.call("#{DCT}license"), **publisher(rows), source: first.call("#{DCT}source"),
                landing_page: first.call("#{DCAT}landingPage"), bbox: area(rows), distributions: distributions,
                parts: [], alternatives: values(rows, "#{GNL}alternativeLayer"),
                cell_value: cell_value(first.call("#{GNL}cellValue")))
    end

    # :category or :measurement for a raster layer (gnl:cellValue), else nil.
    def cell_value(iri)
      case iri
      when "#{GNL}Category" then :category
      when "#{GNL}Measurement" then :measurement
      end
    end

    # Every value of one property, from the one-row-per-value answer.
    def values(rows, property)
      rows.select { |row| row['p'] == property }.map { |row| row['o'] }.uniq
    end

    # The publisher's IRI, and its foaf:name when the record gives one.
    def publisher(rows)
      row = rows.find { |r| r['p'] == "#{DCT}publisher" } || {}
      { publisher: row['o'], publisher_name: row['name'] }
    end

    # The area covered, from the dct:spatial location's dcat:bbox.
    def area(rows)
      Geometry.wkt_bbox(rows.find { |r| r['p'] == "#{DCT}spatial" && r['bbox'] }&.fetch('bbox'))
    end

    def distributions_by_layer(rows)
      rows.group_by { |row| row['layer'] }.transform_values do |layer_rows|
        layer_rows.group_by { |row| row['dist'] }.map { |iri, dist_rows| distribution(iri, dist_rows) }
      end
    end

    def distribution(iri, rows)
      one = ->(property) { values(rows, property).first }
      service = rows.find { |r| r['p'] == "#{DCAT}accessService" && r['endpoint'] } || {}
      Distribution.new(
        iri: iri, title: one.call("#{DCT}title"), download_url: one.call("#{DCAT}downloadURL"),
        access_url: one.call("#{DCAT}accessURL"), media_type: one.call("#{DCAT}mediaType"),
        package_format: one.call("#{DCAT}packageFormat"), crs: one.call("#{DCT}conformsTo"),
        license: one.call("#{DCT}license"), packaged_files: values(rows, "#{GNL}packagedFile").sort,
        unit_attribute: one.call("#{GNL}unitAttribute"), label_attribute: one.call("#{GNL}labelAttribute"),
        filter_attribute: one.call("#{GNL}filterAttribute"), filter_values: values(rows, "#{GNL}filterValue").sort,
        feature_type: one.call("#{GNL}featureType"), coverage: one.call("#{GNL}coverage"),
        service_type: service['servicetype'], service_endpoint: service['endpoint'],
        no_data: number(one.call("#{GNL}noDataValue"))
      )
    end

    def number(text)
      Float(text) unless text.nil?
    rescue ArgumentError
      nil
    end
  end
end
