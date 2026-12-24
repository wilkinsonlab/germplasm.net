require_relative 'sparql'

# The Germplasm.NET FDP Index: the Lean FDP Index that harvests the banks'
# FAIR Data Points and the catalogue of map layers. Open to all; the token
# is only for an index that wants one (the old reference implementation did).
#
# Settings (environment), the new names first:
# - GERMPLASM_INDEX_SPARQL (or FLAIR_GG_INDEX_SPARQL): default
#   https://germplasm.linkeddata.systems/sparql
# - GERMPLASM_INDEX_TOKEN (or FLAIR_GG_INDEX_TOKEN): optional bearer token
module GermplasmIndex
  DEFAULT_SPARQL = 'https://germplasm.linkeddata.systems/sparql'.freeze

  module_function

  def sparql_url
    setting('GERMPLASM_INDEX_SPARQL', 'FLAIR_GG_INDEX_SPARQL').then { |u| u.empty? ? DEFAULT_SPARQL : u }
  end

  def token
    setting('GERMPLASM_INDEX_TOKEN', 'FLAIR_GG_INDEX_TOKEN')
  end

  def configured?
    !sparql_url.empty?
  end

  # @see Sparql.select
  def select(query, limit: Sparql::DEFAULT_LIMIT)
    Sparql.select(sparql_url, query, token: token, limit: limit)
  end

  # The first of these environment variables that is set and not blank.
  def setting(*names)
    names.map { |name| ENV.fetch(name, '').strip }.find { |value| !value.empty? } || ''
  end
end
