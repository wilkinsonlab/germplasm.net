require 'csv'
require 'digest'
require 'json'
require 'securerandom'
require 'uri'
require_relative 'ldp_store'
require_relative 'nanopub'

module Mcp
  # Saves one tool result in the LDP as three public files sharing one random
  # key, so the answer to the model can stay short (Mcp::AnswerBudget) while
  # nothing is lost, and so another tool can take the result by its key:
  # - <key>.csv: the rows (the CSV's link is named by +csv_name+);
  # - <key>.json: the complete answer;
  # - <key>.trig: a nanopublication. Its assertion describes the two files
  #   (with their SHA-256) and says what they were derived from; its
  #   provenance says when, by which tool and from what (+used+);
  # - any extra files a tool makes (elc_map: the map, <key>.tif), described
  #   in the nanopub like the other two.
  #
  # The tools of slice 2 (occurrence_points, unit_coverage) use this. The
  # older savers (FlairGg::Publication, MapLayers::Publication,
  # GermplasmBankUtilities::Publication) do the same with more detail of
  # their own, and could move onto it.
  class SavedResult
    KEY = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/

    attr_reader :key

    # @param title [String] what the files hold, e.g. "GBIF occurrences of Papaver rhoeas"
    # @param method [String] how the result was made, for the nanopub
    # @param derived_from [Array<String>] IRIs the files derive from
    # @param used [Array<String>] IRIs the activity used (sources, inputs)
    # @param rights [String] whom to acknowledge
    # @param extra [Proc, nil] called with (nanopub, activity) to add
    #   provenance of the tool's own
    def initialize(title:, method:, started:, finished:, derived_from:, used:, rights:, extra: nil,
                   key: SecureRandom.uuid)
      @title = title
      @method = method
      @started = started
      @finished = finished
      @derived_from = derived_from.uniq
      @used = used.uniq
      @rights = rights
      @extra = extra
      @key = key
    end

    # Saves when this server has an LDP, and says so when saving failed.
    # @return [Hash, nil] the links; nil without an LDP; {'error'} on failure
    def self.save(**kwargs, &)
      return unless LdpStore.configured?

      new(**kwargs.except(:csv_name, :header, :rows, :answer, :extra_files))
        .publish(kwargs.fetch(:csv_name), kwargs.fetch(:header), kwargs.fetch(:rows), kwargs.fetch(:answer),
                 extra_files: kwargs.fetch(:extra_files, []))
    rescue Http::Error => e
      { 'error' => "The results could not be saved (#{e.message}); the answer above is still valid." }
    end

    # @param csv_name [String] the CSV link's name in the answer, e.g. 'points_csv'
    # @param header [Array<String>] the CSV's columns
    # @param rows [Array<Array>] its rows
    # @param answer [Hash] the complete answer (without these links)
    # @param extra_files [Array<Hash>] more files: {link:, extension:, body:, content_type:, title:};
    #   each is saved as <key>.<extension>, its link named +link+ in the result
    # @return [Hash] {'key', csv_name, 'answer_json', each extra link, 'nanopub'}
    def publish(csv_name, header, rows, answer, extra_files: [])
      csv = CSV.generate { |out| ([header] + rows).each { |row| out << row } }
      json = JSON.pretty_generate(answer)
      urls = { 'key' => @key, csv_name => LdpStore.put("#{@key}.csv", csv, 'text/csv'),
               'answer_json' => LdpStore.put("#{@key}.json", json, 'application/json') }
      extra = extra_files.map do |file|
        url = LdpStore.put("#{@key}.#{file[:extension]}", file[:body], file[:content_type])
        urls[file[:link]] = url
        file.merge(url: url)
      end
      trig = nanopub(urls[csv_name], csv, urls['answer_json'], json, extra).to_trig
      urls.merge('nanopub' => LdpStore.put("#{@key}.trig", trig, 'application/trig'))
    end

    # @return [Nanopub]
    def nanopub(csv_url, csv, json_url, json, extra = [])
      pub = Nanopub.new(LdpStore.url_for("#{@key}.trig"))
      describe_file(pub, csv_url, csv, 'text/csv', "#{@title}: the rows")
      describe_file(pub, json_url, json, 'application/json', "#{@title}: the complete answer")
      extra.each do |file|
        describe_file(pub, file[:url], file[:body], file[:content_type], "#{@title}: #{file[:title]}")
      end
      activity = pub.sub('activity')
      pub.provenance(pub.sub('assertion'), prov(:wasGeneratedBy), activity)
      pub.provenance(activity, rdf(:type), prov(:Activity))
      pub.provenance(activity, prov(:startedAtTime), Nanopub.date_time(@started))
      pub.provenance(activity, prov(:endedAtTime), Nanopub.date_time(@finished))
      pub.provenance(activity, prov(:wasAssociatedWith), Nanopub::AGENT)
      pub.provenance(activity, dct(:description), @method)
      @used.each { |iri| pub.provenance(activity, prov(:used), Nanopub.iri(iri)) }
      @extra&.call(pub, activity)
      pub.stamp(@finished)
      pub.pubinfo(pub.this, dct(:rights), @rights)
      pub
    end

    # The saved files of a result, by key: its answer and its CSV text.
    # @raise [Mcp::ToolError] for a key that is malformed or names nothing
    def self.load(key, what)
      key = key.to_s.strip
      raise ToolError, "#{what} must be a key as a tool gave it (e.g. 0b6e...-...), not \"#{key}\"." \
        unless key.match?(KEY)
      raise ToolError, 'This server keeps no files, so keys cannot be used here.' unless LdpStore.configured?

      [LdpStore.get_json("#{key}.json"), LdpStore.get_text("#{key}.csv")]
    rescue Http::Error => e
      unless e.status == 404
        raise SourceError, "The store of saved results (#{URI(LdpStore.host).host}) did not answer (#{e.message}). " \
                           'This is a problem on the server; try again later.'
      end

      raise ToolError, "Nothing is saved under the key #{key} (#{what}). Use a key exactly as a tool returned it."
    end

    private

    def dct(name) = Nanopub.iri("#{Nanopub::DCT}#{name}")
    def prov(name) = Nanopub.iri("#{Nanopub::PROV}#{name}")
    def rdf(name) = Nanopub.iri("#{Nanopub::RDF}#{name}")

    def describe_file(pub, url, body, format, title)
      file = Nanopub.iri(url)
      pub.assertion(file, rdf(:type), Nanopub.iri("#{Nanopub::DCAT}Distribution"))
      pub.assertion(file, dct(:format), format)
      pub.assertion(file, dct(:identifier), "sha256:#{Digest::SHA256.hexdigest(body)}")
      pub.assertion(file, dct(:title), title)
      @derived_from.each { |iri| pub.assertion(file, prov(:wasDerivedFrom), Nanopub.iri(iri)) }
    end
  end
end
