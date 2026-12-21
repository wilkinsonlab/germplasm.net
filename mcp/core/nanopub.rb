require 'time'
require_relative 'http'

# A minimal, unsigned nanopublication: Head, assertion, provenance and
# pubinfo graphs, written as TriG. Moved from the FLAIR-GG VP
# (lib/mcp_tools/provenance/nanopub.rb, which used the rdf gems); written
# out by hand here, to keep the image to a few gems. The specs read the
# output back with a real TriG parser (rdf-trig, a test-only gem).
#
# +this+ is the nanopub's own URL in the LDP, so it resolves (Mark
# Wilkinson's choice for the VP, 2026-12-10). The creator is this server,
# named by its project URL.
class Nanopub
  Iri = Struct.new(:value)
  Typed = Struct.new(:value, :datatype)

  NP = 'http://www.nanopub.org/nschema#'.freeze
  PROV = 'http://www.w3.org/ns/prov#'.freeze
  DCT = 'http://purl.org/dc/terms/'.freeze
  DCAT = 'http://www.w3.org/ns/dcat#'.freeze
  RDF = 'http://www.w3.org/1999/02/22-rdf-syntax-ns#'.freeze
  RDFS = 'http://www.w3.org/2000/01/rdf-schema#'.freeze
  XSD = 'http://www.w3.org/2001/XMLSchema#'.freeze
  PREFIXES = { 'np' => NP, 'prov' => PROV, 'dct' => DCT, 'dcat' => DCAT, 'rdf' => RDF, 'rdfs' => RDFS,
               'xsd' => XSD }.freeze

  AGENT = Iri.new(Http::PROJECT_URL)
  VERSION = File.read(File.expand_path('../VERSION', __dir__)).strip

  LOCAL_NAME = /\A[A-Za-z_][A-Za-z0-9_-]*\z/
  LITERAL_ESCAPES = { '\\' => '\\\\', '"' => '\\"', "\n" => '\\n', "\r" => '\\r', "\t" => '\\t' }.freeze

  def self.iri(value)
    Iri.new(value.to_s)
  end

  def self.date_time(time)
    Typed.new(time.utc.iso8601, "#{XSD}dateTime")
  end

  attr_reader :this

  # @param uri [String] the nanopub's own IRI; its graphs and blank-free
  #   nodes are named +uri#name+ ({#sub})
  def initialize(uri)
    @this = Nanopub.iri(uri)
    @sub = "#{uri}#"
    @quads = []
    head
  end

  # A node of this nanopub, e.g. sub('retrieval').
  def sub(name)
    Iri.new("#{@sub}#{name}")
  end

  def assertion(subject, predicate, object)
    add(subject, predicate, object, sub('assertion'))
  end

  def provenance(subject, predicate, object)
    add(subject, predicate, object, sub('provenance'))
  end

  def pubinfo(subject, predicate, object)
    add(subject, predicate, object, sub('pubinfo'))
  end

  # Creator (this server and its version) and creation time.
  def stamp(created)
    pubinfo(@this, Nanopub.iri("#{DCT}creator"), AGENT)
    pubinfo(@this, Nanopub.iri("#{DCT}created"), Nanopub.date_time(created))
    pubinfo(AGENT, Nanopub.iri("#{DCT}hasVersion"), VERSION)
  end

  def to_trig
    prefixes = PREFIXES.merge('sub' => @sub)
    out = prefixes.map { |prefix, ns| "@prefix #{prefix}: <#{ns}> .\n" }.join << "\n"
    @quads.group_by(&:last).each do |graph, quads|
      out << "#{write(graph)} {\n"
      quads.each { |s, p, o, _| out << "  #{write(s)} #{write(p)} #{write(o)} .\n" }
      out << "}\n\n"
    end
    out
  end

  private

  def head
    add(@this, Nanopub.iri("#{RDF}type"), Nanopub.iri("#{NP}Nanopublication"), sub('Head'))
    add(@this, Nanopub.iri("#{NP}hasAssertion"), sub('assertion'), sub('Head'))
    add(@this, Nanopub.iri("#{NP}hasProvenance"), sub('provenance'), sub('Head'))
    add(@this, Nanopub.iri("#{NP}hasPublicationInfo"), sub('pubinfo'), sub('Head'))
  end

  def add(subject, predicate, object, graph)
    @quads << [subject, predicate, object, graph]
  end

  def write(term)
    case term
    when Iri then compact(term.value)
    when Typed then "#{literal(term.value)}^^#{compact(term.datatype)}"
    else literal(term.to_s)
    end
  end

  # A prefixed name when the IRI is in a known namespace and the rest is a
  # plain name; otherwise the whole IRI.
  def compact(iri)
    PREFIXES.merge('sub' => @sub).each do |prefix, ns|
      local = iri.delete_prefix(ns)
      return "#{prefix}:#{local}" if iri.start_with?(ns) && local.match?(LOCAL_NAME)
    end
    "<#{iri.gsub(/[\x00-\x20<>"{}|^`\\]/) { |c| format('%%%02X', c.ord) }}>"
  end

  def literal(text)
    escaped = text.gsub(/[\\"\n\r\t]/, LITERAL_ESCAPES)
                  .gsub(/[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]/) { |c| format('\\u%04X', c.ord) }
    "\"#{escaped}\""
  end
end
