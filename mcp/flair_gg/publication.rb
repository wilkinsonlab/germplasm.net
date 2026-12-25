require 'csv'
require 'digest'
require 'json'
require 'securerandom'
require_relative '../core/ldp_store'
require_relative '../core/nanopub'

module FlairGg
  # Saves one answer gathered from the FLAIR-GG banks in the LDP, as three
  # public files sharing one random key (as assign_units and
  # collection_timing do), so the answer to the model can stay short
  # (Mcp::AnswerBudget) while nothing is lost:
  # - <key>.csv: every row from every bank, with the bank's endpoint first;
  # - <key>.json: the complete answer;
  # - <key>.trig: a nanopublication. Its assertion describes the two files
  #   (with their SHA-256) and says they derive from the banks' services;
  #   its provenance says when they were asked and by what. Banks that
  #   failed are not cited: they contributed nothing.
  class Publication
    # @param tool [String] the tool's name, for the method description
    # @param title [String] what the files hold, e.g. "Collecting sites of Papaver rhoeas"
    # @param columns [Array<String>] the rows' fields, in CSV order
    # @param banks [Hash{String => Hash}] endpoint => {rows: [...]} or {error:}
    def initialize(tool:, title:, columns:, banks:, started:, finished:, key: SecureRandom.uuid)
      @tool = tool
      @title = title
      @columns = columns
      @banks = banks
      @started = started
      @finished = finished
      @key = key
    end

    # @param answer [Hash] the complete answer (without these links)
    # @return [Hash] {key:, records_csv:, answer_json:, nanopub:}
    def publish(answer)
      csv = to_csv
      json = JSON.pretty_generate(answer)
      urls = { key: @key,
               records_csv: LdpStore.put("#{@key}.csv", csv, 'text/csv'),
               answer_json: LdpStore.put("#{@key}.json", json, 'application/json') }
      urls.merge(nanopub: LdpStore.put("#{@key}.trig", nanopub(urls, csv, json).to_trig, 'application/trig'))
    end

    def to_csv
      CSV.generate do |csv|
        csv << ['bank', *@columns]
        answered.each do |endpoint, result|
          rows(result).each { |row| csv << [endpoint, *row.values_at(*@columns)] }
        end
      end
    end

    # @return [Nanopub]
    def nanopub(urls, csv, json)
      pub = Nanopub.new(LdpStore.url_for("#{@key}.trig"))
      describe_file(pub, Nanopub.iri(urls[:records_csv]), csv, 'text/csv', "#{@title}: every row from every bank")
      describe_file(pub, Nanopub.iri(urls[:answer_json]), json, 'application/json', "#{@title}: the complete answer")
      provenance(pub)
      pub.stamp(@finished)
      pub.pubinfo(pub.this, dct(:rights), 'The rows come from the FLAIR-GG germplasm banks named as sources ' \
                                          '(each endpoint is one bank\'s service). Acknowledge them when you ' \
                                          'use these results.')
      pub
    end

    private

    def answered
      @banks.reject { |_endpoint, result| error?(result) }
    end

    def error?(result)
      result.is_a?(Hash) && (result.key?(:error) || result.key?('error'))
    end

    def rows(result)
      result[:rows] || result['rows'] || []
    end

    def dct(name) = Nanopub.iri("#{Nanopub::DCT}#{name}")
    def prov(name) = Nanopub.iri("#{Nanopub::PROV}#{name}")
    def rdf(name) = Nanopub.iri("#{Nanopub::RDF}#{name}")

    def describe_file(pub, url, body, format, title)
      pub.assertion(url, rdf(:type), Nanopub.iri("#{Nanopub::DCAT}Distribution"))
      pub.assertion(url, dct(:format), format)
      pub.assertion(url, dct(:identifier), "sha256:#{Digest::SHA256.hexdigest(body)}")
      pub.assertion(url, dct(:title), title)
      answered.each_key { |endpoint| pub.assertion(url, prov(:wasDerivedFrom), Nanopub.iri(endpoint)) }
    end

    def provenance(pub)
      activity = pub.sub('query')
      pub.provenance(pub.sub('assertion'), prov(:wasGeneratedBy), activity)
      pub.provenance(activity, rdf(:type), prov(:Activity))
      pub.provenance(activity, prov(:startedAtTime), Nanopub.date_time(@started))
      pub.provenance(activity, prov(:endedAtTime), Nanopub.date_time(@finished))
      pub.provenance(activity, prov(:wasAssociatedWith), Nanopub::AGENT)
      pub.provenance(activity, dct(:description),
                     "Every FLAIR-GG bank offering this service was asked, by the Germplasm.NET MCP server's " \
                     "#{@tool} tool; the rows are the banks' own, as they answered.")
      answered.each_key { |endpoint| pub.provenance(activity, prov(:used), Nanopub.iri(endpoint)) }
    end
  end
end
