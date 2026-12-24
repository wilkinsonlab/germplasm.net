require_relative '../core/germplasm_index'
require_relative 'layer'

module MapLayers
  # Finds map layers in the Germplasm.NET FDP Index: datasets typed
  # gnl:MapLayer, harvested from Lean FAIR Data Points (see
  # map-layers-fdp-draft/ and vocab/map-layers.ttl at the repository root).
  # Nothing about any particular layer is written in this code: a new layer
  # is a new DCAT record, and appears here once the index has harvested it.
  #
  # Two queries, one for the layers and one for their distributions. Each
  # returns ONE ROW PER PROPERTY VALUE (?p ?o), which Ruby then regroups: a
  # row per layer with one column per property would multiply out every
  # multi-valued property (themes x distributions x ...). Each query also
  # binds the layer first (?layer a gnl:MapLayer), so Virtuoso does not
  # scan the whole store for every OPTIONAL.
  module Catalog
    GNL = 'https://wilkinsonlab.github.io/germplasm.net/vocab/map-layers#'.freeze
    DCAT = 'http://www.w3.org/ns/dcat#'.freeze
    DCT = 'http://purl.org/dc/terms/'.freeze
    CACHE_SECONDS = 600
    ROW_LIMIT = 10_000

    PREFIXES = <<~SPARQL.freeze
      PREFIX gnl: <#{GNL}>
      PREFIX dcat: <#{DCAT}>
      PREFIX dct: <#{DCT}>
      PREFIX foaf: <http://xmlns.com/foaf/0.1/>
    SPARQL

    LAYER_QUERY = <<~SPARQL.freeze
      #{PREFIXES}SELECT DISTINCT ?layer ?p ?o ?name ?bbox WHERE {
        ?layer a gnl:MapLayer .
        VALUES ?p { dct:title dct:description gnl:unitKind dcat:theme dct:license dct:publisher dct:source
                    dcat:landingPage dct:spatial }
        ?layer ?p ?o .
        OPTIONAL { ?o foaf:name ?name }
        OPTIONAL { ?o dcat:bbox ?bbox }
      }
    SPARQL

    DISTRIBUTION_QUERY = <<~SPARQL.freeze
      #{PREFIXES}SELECT DISTINCT ?layer ?dist ?p ?o ?endpoint ?servicetype WHERE {
        ?layer a gnl:MapLayer ; dcat:distribution ?dist .
        VALUES ?p { dct:title dcat:downloadURL dcat:accessURL dcat:mediaType dcat:packageFormat dct:conformsTo
                    dct:license gnl:packagedFile gnl:unitAttribute gnl:labelAttribute gnl:filterAttribute
                    gnl:filterValue gnl:featureType dcat:accessService }
        ?dist ?p ?o .
        OPTIONAL { ?o dcat:endpointURL ?endpoint ; dct:conformsTo ?servicetype }
      }
    SPARQL

    module_function

    # Every registered layer, optionally narrowed down.
    # @param covering [Array<Float>, nil] a bounding box the layer must cover
    # @param text [String, nil] words to find in the title, description or
    #   unit kind (case ignored; all must appear)
    # @param theme [String, nil] an INSPIRE theme IRI, or its last part ("au")
    # @return [Array<Layer>]
    def layers(covering: nil, text: nil, theme: nil, now: Time.now)
      all(now).select do |layer|
        (covering.nil? || layer.covers?(covering)) && matches_text?(layer, text) && matches_theme?(layer, theme)
      end
    end

    # @return [Layer, nil]
    def find(iri, now: Time.now)
      all(now).find { |layer| layer.iri == iri }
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
      layers.map { |iri, rows| layer(iri, rows, distributions.fetch(iri, [])) }.sort_by { |layer| layer.title.to_s }
    end

    def layer(iri, rows, distributions)
      first = ->(property) { values(rows, property).first }
      Layer.new(iri: iri, title: first.call("#{DCT}title"), description: first.call("#{DCT}description"),
                unit_kind: first.call("#{GNL}unitKind"), themes: values(rows, "#{DCAT}theme"),
                license: first.call("#{DCT}license"), **publisher(rows), source: first.call("#{DCT}source"),
                landing_page: first.call("#{DCAT}landingPage"), bbox: area(rows), distributions: distributions)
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
        feature_type: one.call("#{GNL}featureType"), service_type: service['servicetype'],
        service_endpoint: service['endpoint']
      )
    end

    def matches_text?(layer, text)
      return true if text.to_s.strip.empty?

      haystack = [layer.title, layer.description, layer.unit_kind].join(' ').downcase
      text.downcase.split.all? { |word| haystack.include?(word) }
    end

    def matches_theme?(layer, theme)
      return true if theme.to_s.strip.empty?

      layer.themes.any? { |t| t == theme || t.end_with?("/#{theme}") }
    end
  end
end
