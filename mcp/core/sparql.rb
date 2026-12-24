require_relative 'http'

# Read-only SPARQL SELECT over HTTP, for any endpoint. Moved out of
# FlairGg::Client (2026-12-24) so that sources other than FLAIR-GG (map
# layers, for a start) can query an index without depending on FLAIR-GG.
module Sparql
  DEFAULT_LIMIT = 100

  module_function

  # Runs +query+ on +endpoint+. A LIMIT is added when the query has none.
  # @param token [String, nil] sent as a bearer token when given
  # @return [Array<Hash{String => String}>] one hash per result row, every
  #   value as a string (unbound variables are left out of the row)
  # @raise [ArgumentError] if the query is not a SELECT
  # @raise [Http::Error] if the endpoint refuses or fails the query
  def select(endpoint, query, token: nil, limit: DEFAULT_LIMIT)
    query = query.to_s.strip
    raise ArgumentError, 'Only SELECT queries are supported' unless select?(query)

    query = "#{query} LIMIT #{limit}" unless query.match?(/\bLIMIT\s+\d+\b/i)
    headers = { 'Accept' => 'application/sparql-results+json' }
    headers['Authorization'] = "Bearer #{token}" unless token.to_s.empty?
    body = Http.post_form(endpoint, { query: query }, headers: headers)
    Array(body.dig('results', 'bindings')).map { |row| row.transform_values { |cell| cell['value'].to_s } }
  end

  # Only PREFIX declarations may come before SELECT (the VP's own rule).
  def select?(query)
    query.match?(/\A(?:PREFIX\s+\S*:\s*<[^>]*>\s*)*SELECT\b/i)
  end
end
