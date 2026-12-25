module MapLayers
  # The SPARQL that Catalog sends to the Germplasm.NET FDP Index, kept in one
  # place so it can be read (and tried on the index) on its own.
  module Catalog
    GNL = 'https://w3id.org/germplasm-net/vocab/map-layers#'.freeze
    DCAT = 'http://www.w3.org/ns/dcat#'.freeze
    DCT = 'http://purl.org/dc/terms/'.freeze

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
                    dcat:landingPage dct:spatial gnl:alternativeLayer gnl:cellValue }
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
                    gnl:filterValue gnl:featureType gnl:coverage gnl:noDataValue dcat:accessService }
        ?dist ?p ?o .
        OPTIONAL { ?o dcat:endpointURL ?endpoint ; dct:conformsTo ?servicetype }
      }
    SPARQL

    # The member is bound first, then either way of saying it belongs: DCAT 3's
    # dcat:inSeries on the member, or Dublin Core's dct:hasPart on the parent.
    PART_QUERY = <<~SPARQL.freeze
      #{PREFIXES}SELECT DISTINCT ?layer ?part WHERE {
        ?part a gnl:MapLayer .
        { ?part dcat:inSeries ?layer } UNION { ?layer dct:hasPart ?part }
        ?layer a gnl:MapLayer .
      }
    SPARQL
  end
end
