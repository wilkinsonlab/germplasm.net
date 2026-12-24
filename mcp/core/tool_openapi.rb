require 'json'
require 'uri'

module Mcp
  # Builds an OpenAPI 3.0 document that describes ONE MCP tool as one HTTP
  # call: a JSON-RPC 2.0 "tools/call" POST to the server, with the tool's
  # name fixed and its inputSchema as the arguments.
  #
  # Why: each tool is published as its own dcat:DataService (one record and
  # one dct:type per tool, so services stay modular), and the FLAIR-GG Virtual
  # Platform reads a data service's dcat:endpointDescription as OpenAPI. The
  # document is built from the tool's own tools/list entry, so it says only
  # what the server itself declares.
  module ToolOpenapi
    JSONRPC_VERSION = '2.0'.freeze

    module_function

    # +definition+ is one entry of a tools/list result (string or symbol keys).
    # +endpoint_url+ is the server's MCP address, e.g. https://vp.linkeddata.systems/mcp.
    def document(definition, endpoint_url:, server_version:, protocol_version:)
      tool = stringify(definition)
      name = tool.fetch('name')
      uri = URI(endpoint_url)
      {
        'openapi' => '3.0.3',
        'info' => info(tool, server_version, protocol_version),
        'servers' => [{ 'url' => "#{uri.scheme}://#{uri.host}#{port_suffix(uri)}" }],
        'paths' => { uri.path => { 'post' => operation(tool, name) } },
        'x-mcp' => { 'tool' => name, 'protocolVersion' => protocol_version,
                     'annotations' => tool['annotations'] || {} }
      }
    end

    def info(tool, server_version, protocol_version)
      {
        'title' => "Germplasm.NET MCP tool: #{tool['name']}",
        'version' => server_version,
        'description' => "#{tool['description']}\n\n" \
                         "This tool is one tool of a Model Context Protocol (MCP #{protocol_version}) " \
                         'server. MCP clients call it with tools/call; this document describes that ' \
                         'one call as a plain JSON-RPC 2.0 POST, for clients that read OpenAPI.'
      }
    end

    def operation(tool, name)
      {
        'operationId' => name,
        'summary' => tool['title'] || name,
        'requestBody' => { 'required' => true,
                           'content' => { 'application/json' => { 'schema' => request_schema(tool, name) } } },
        'responses' => { '200' => { 'description' => 'A JSON-RPC 2.0 response. On success, result.content[0].text ' \
                                                     "holds the tool's answer as JSON; result.isError is true " \
                                                     'when the tool reports a problem the caller can fix.',
                                    'content' => { 'application/json' => { 'schema' => response_schema } } } }
      }
    end

    def request_schema(tool, name)
      {
        'type' => 'object',
        'required' => %w[jsonrpc id method params],
        'properties' => {
          'jsonrpc' => { 'type' => 'string', 'enum' => [JSONRPC_VERSION] },
          'id' => { 'type' => 'integer', 'description' => 'Any number; the response repeats it.' },
          'method' => { 'type' => 'string', 'enum' => ['tools/call'] },
          'params' => {
            'type' => 'object',
            'required' => %w[name arguments],
            'properties' => {
              'name' => { 'type' => 'string', 'enum' => [name] },
              'arguments' => tool['inputSchema'] || { 'type' => 'object' }
            }
          }
        }
      }
    end

    def response_schema
      {
        'type' => 'object',
        'properties' => {
          'jsonrpc' => { 'type' => 'string' },
          'id' => { 'type' => 'integer' },
          'result' => {
            'type' => 'object',
            'properties' => {
              'content' => { 'type' => 'array', 'items' => { 'type' => 'object' } },
              'isError' => { 'type' => 'boolean' }
            }
          },
          'error' => { 'type' => 'object' }
        }
      }
    end

    def port_suffix(uri)
      uri.port == uri.default_port ? '' : ":#{uri.port}"
    end

    def stringify(hash) = JSON.parse(JSON.generate(hash))
  end
end
