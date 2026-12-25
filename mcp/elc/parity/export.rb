# Makes an ELC map (the defaults: the Peninsula and the Balearics at 30") from the live sources, with the
# layer records read from a local copy of the catalogue, and writes each component's table for check.R:
# the variables of every cell of the area, our cluster, and whether the cell was in the k-means sample.
# Saves nothing in the LDP. See README.md.
#   ruby elc/parity/export.rb CATALOG.ttl OUT_FOLDER
require 'sparql'
require 'rdf/turtle'
require_relative '../../germplasm_net'

catalog, out = ARGV
abort 'usage: ruby elc/parity/export.rb CATALOG.ttl OUT_FOLDER' unless catalog && out

# The layer records, from the file instead of the FDP Index.
REPOSITORY = RDF::Repository.load(catalog, format: :ttl)
module GermplasmIndex
  def self.select(query, limit: nil) # rubocop:disable Lint/UnusedMethodArgument
    SPARQL.execute(query, REPOSITORY).map { |solution| solution.to_h.to_h { |k, v| [k.to_s, v.to_s] } }
  end
end

# Keeps each component's table, clusters and sample as the map is made.
CAPTURED = [] # rubocop:disable Style/MutableConstant -- filled while the map is made
Elc::Clustering.singleton_class.prepend(Module.new do
  def run(values, max_k:, rng:, sample: Elc::Clustering::SAMPLE)
    rows = sample_rows(values.shape[0], sample, rng.dup) # the same draw as run's own
    super.tap { |result| CAPTURED << [values, result, rows] }
  end
end)

made = Elc::MapMaker.new(find: ->(iri) { MapLayers::Catalog.find(iri) }).make
puts "#{made.cells} cells, #{made.legend.size} categories"
Elc::Variables::COMPONENTS.zip(CAPTURED).each do |name, (values, result, rows)|
  in_sample = Array.new(values.shape[0], 0)
  rows.each { |r| in_sample[r] = 1 }
  names = made.components[name][:variables].map { |v| v['name'] }
  labels = result.labels.to_a
  File.open(File.join(out, "#{name}.csv"), 'w') do |file|
    file.puts((names + %w[ours in_sample]).join(','))
    values.to_a.each_with_index do |row, i|
      file.puts((row.map { |v| v.round(6) } + [labels[i], in_sample[i]]).join(','))
    end
  end
  puts "#{name}: #{names.join(', ')}; k=#{result.k}; BIC #{result.bic.map { |b| b.round(1) }.inspect}"
end
