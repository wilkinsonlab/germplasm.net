require 'digest'
require 'json'
require 'securerandom'
require_relative '../core/ldp_store'
require_relative '../core/nanopub'
require_relative 'bank_collections'
require_relative 'records'
require_relative 'chart'

module GermplasmBankUtilities
  # Saves one collection_timing answer in the LDP as three public files,
  # sharing one random key:
  # - <key>.csv: every record with coordinates ({Records}), for maps;
  # - <key>.json: the timing answer itself (monthly counts);
  # - <key>.trig: a nanopub about both files. The assertion names them
  #   with their SHA-256; the provenance says what was queried, when, and
  #   what this server derived; the pubinfo names the server and its version.
  # Moved from the FLAIR-GG VP (lib/mcp_tools/timing/publication.rb, 0.4.9).
  class Publication
    GBIF_API = 'https://api.gbif.org/v1/occurrence/search'.freeze
    INAT_API = 'https://api.inaturalist.org/v1/observations'.freeze
    DWC = 'http://rs.tdwg.org/dwc/terms/'.freeze
    DERIVATION = 'The Germplasm.NET MCP server converted bank coordinates to decimal degrees (the bank\'s own ' \
                 'values are kept in verbatimLatitude/verbatimLongitude), placed bank sites in areas with ' \
                 'GBIF\'s GADM reverse geocoder, left iNaturalist\'s copies out of the GBIF rows, and counted ' \
                 'records per month. Bank dates without a month are not placed in one.'.freeze

    attr_reader :key

    # A saved answer, for drawing its chart.
    # @param key [String] a UUID, checked here: it is part of a URL
    # @return [Hash] the parsed answer
    # @raise [Http::Error] status 404 when nothing is saved under the key
    def self.saved_answer(key)
      raise ArgumentError, 'not a chart key' unless key.match?(Chart::KEY)

      LdpStore.get_json("#{key}.json")
    end

    # @param context [Hash] species:, taxa:, areas: (labels and GADM ids),
    #   providers: (bank endpoint => count or error), started:, finished:
    def initialize(context, key: SecureRandom.uuid)
      @context = context
      @key = key
    end

    # @param rows [Array<Hash>] {Records} rows
    # @param answer [Hash] the tool's answer (without these links)
    # @return [Hash] {key:, records_csv:, answer_json:, nanopub:}
    def publish(rows, answer)
      csv = Records.to_csv(rows)
      json = JSON.pretty_generate(answer)
      urls = {
        key: @key,
        records_csv: LdpStore.put("#{@key}.csv", csv, 'text/csv'),
        answer_json: LdpStore.put("#{@key}.json", json, 'application/json')
      }
      trig = nanopub(urls, csv, json, rows, answer).to_trig
      urls.merge(nanopub: LdpStore.put("#{@key}.trig", trig, 'application/trig'))
    end

    # @return [Nanopub]
    def nanopub(urls, csv, json, rows, answer)
      pub = Nanopub.new(LdpStore.url_for("#{@key}.trig"))
      describe_records(pub, Nanopub.iri(urls[:records_csv]), csv, rows)
      describe_answer(pub, Nanopub.iri(urls[:answer_json]), json, answer)
      retrieval(pub)
      pub.stamp(@context[:finished])
      pub.pubinfo(pub.this, dct(:rights),
                  'Each record keeps its source\'s licence and link (license, references and recordedBy ' \
                  'columns of the CSV).')
      pub
    end

    private

    def dct(name) = Nanopub.iri("#{Nanopub::DCT}#{name}")
    def prov(name) = Nanopub.iri("#{Nanopub::PROV}#{name}")
    def rdf(name) = Nanopub.iri("#{Nanopub::RDF}#{name}")
    def rdfs(name) = Nanopub.iri("#{Nanopub::RDFS}#{name}")

    def file(pub, url, body, format, title)
      pub.assertion(url, rdf(:type), Nanopub.iri("#{Nanopub::DCAT}Distribution"))
      pub.assertion(url, dct(:format), format)
      pub.assertion(url, dct(:identifier), "sha256:#{Digest::SHA256.hexdigest(body)}")
      pub.assertion(url, dct(:title), title)
      subjects(pub, url)
      @context[:areas].each { |area| pub.assertion(url, dct(:spatial), area) }
    end

    def subjects(pub, url)
      gbif = @context.dig(:taxa, :gbif)
      inat = @context.dig(:taxa, :inaturalist)
      taxa = []
      taxa << "https://www.gbif.org/species/#{gbif[:key]}" if gbif.is_a?(Hash) && gbif[:key]
      taxa << "https://www.inaturalist.org/taxa/#{inat[:id]}" if inat.is_a?(Hash) && inat[:id]
      taxa.each { |taxon| pub.assertion(url, dct(:subject), Nanopub.iri(taxon)) }
    end

    def describe_records(pub, url, csv, rows)
      file(pub, url, csv, 'text/csv', "#{@context[:species]}: records with coordinates")
      pub.assertion(url, dct(:conformsTo), Nanopub.iri(DWC))
      counts = rows.group_by { |r| r['source'] }.transform_values(&:size)
      pub.assertion(url, rdfs(:comment), "#{rows.size} records: #{counts.map { |s, n| "#{s} #{n}" }.join(', ')}")
    end

    def describe_answer(pub, url, json, answer)
      file(pub, url, json, 'application/json', "#{@context[:species]}: records per calendar month by source")
      pub.assertion(url, rdfs(:seeAlso), Nanopub.iri(answer[:chart_url])) if answer[:chart_url]
    end

    def retrieval(pub)
      activity = pub.sub('retrieval')
      pub.provenance(pub.sub('assertion'), prov(:wasGeneratedBy), activity)
      pub.provenance(activity, rdf(:type), prov(:Activity))
      pub.provenance(activity, prov(:startedAtTime), Nanopub.date_time(@context[:started]))
      pub.provenance(activity, prov(:endedAtTime), Nanopub.date_time(@context[:finished]))
      pub.provenance(activity, prov(:wasAssociatedWith), Nanopub::AGENT)
      pub.provenance(activity, dct(:description),
                     "collection_timing MCP tool: #{@context[:species]} in #{@context[:areas].join('; ')}")
      sources(pub, activity)
      derivation = pub.sub('derivation')
      pub.provenance(derivation, rdf(:type), prov(:Activity))
      pub.provenance(derivation, dct(:description), DERIVATION)
      pub.provenance(derivation, prov(:used), activity)
      pub.provenance(pub.sub('assertion'), prov(:wasGeneratedBy), derivation)
    end

    def sources(pub, activity)
      endpoints = @context[:providers].keys + [GBIF_API, INAT_API]
      endpoints.each do |endpoint|
        pub.provenance(activity, prov(:used), Nanopub.iri(endpoint))
        pub.provenance(pub.sub('assertion'), prov(:wasDerivedFrom), Nanopub.iri(endpoint))
      end
      @context[:providers].each do |endpoint, result|
        note = if result.is_a?(Hash) then "error: #{result[:error] || result['error']}"
               else "#{result} row#{'s' unless result == 1}"
               end
        pub.provenance(Nanopub.iri(endpoint), rdfs(:comment), "FLAIR-GG bank query answered with #{note}")
      end
      query = pub.sub('bank_query')
      pub.provenance(activity, prov(:used), query)
      pub.provenance(query, rdf(:type), prov(:Entity))
      pub.provenance(query, dct(:format), 'application/sparql-query')
      pub.provenance(query, rdf(:value), BankCollections.query_for(@context[:species]))
    end
  end
end
