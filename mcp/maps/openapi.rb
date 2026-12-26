require_relative 'lookup'

module Maps
  # The OpenAPI document of the map-page lookup (Lookup), the
  # dcat:endpointDescription of its DCAT record in
  # Germplasm-NET/germplasm-net-tools (fdp/openapi/map_page.json), written
  # with the tools' documents by bin/write_tool_openapi.rb. A one-line
  # description (Mark, 2026-12-26): the page is for people, not for agents,
  # so there is nothing to teach a model here.
  module Openapi
    module_function

    def document(public_url:, server_version:)
      base = public_url.chomp('/')
      {
        'openapi' => '3.0.3',
        'info' => { 'title' => 'Germplasm.NET map page lookup', 'version' => server_version,
                    'description' => 'Gives the address of the map page of a saved gap-analysis result ' \
                                     '(unit_coverage, assign_units or elc_map), from its key.' },
        'servers' => [{ 'url' => base }],
        'paths' => { PATH.chomp('/') => { 'get' => operation } }
      }
    end

    def operation
      { 'operationId' => 'map_page', 'summary' => 'Map page of a saved result',
        'parameters' => [{ 'name' => 'key', 'in' => 'query', 'required' => true,
                           'description' => "The result's key (files.key in the answer of unit_coverage, " \
                                            'assign_units or elc_map).',
                           'schema' => { 'type' => 'string', 'format' => 'uuid',
                                         'example' => Lookup::EXAMPLE_KEY } }],
        'responses' => responses }
    end

    def responses
      error = { 'type' => 'object', 'properties' => { 'error' => { 'type' => 'string' } } }
      text = { 'type' => 'string' }
      found = { 'type' => 'object', 'properties' => {
        'key' => text, 'map_page' => text.merge('format' => 'uri'), 'title' => text, 'kind' => text,
        'map' => text, 'data' => text.merge('format' => 'uri'),
        'field_waypoints' => { 'type' => 'object', 'properties' => { 'gpx' => text, 'kml' => text } }
      } }
      {
        '200' => json('The map page\'s address, with what the result is.', found),
        '400' => json('No key, or not a key.', error),
        '404' => json('Nothing is saved under the key, or what is saved cannot be drawn.', error),
        '503' => json('The store of saved results did not answer; try again later.', error)
      }
    end

    def json(description, schema)
      { 'description' => description, 'content' => { 'application/json' => { 'schema' => schema } } }
    end
  end
end
