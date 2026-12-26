require 'json'
require 'uri'

module Mcp
  # Builds an OpenAPI 3.0 document for ONE tool, as the plain web service it
  # also is: GET /mcp/tools/<name> with one query parameter per argument
  # (see Mcp::QueryArguments). The server also takes POST with the arguments
  # as a JSON object, for programs with long lists; the document says so in
  # words but describes only the GET, so a form built from it (the Virtual
  # Platform's) shows one field per argument and no second, JSON way in
  # (Mark, 2026-12-24).
  #
  # Why: each tool is published as its own dcat:DataService (one record and
  # one dct:type per tool, in Germplasm-NET/germplasm-net-tools), and the
  # FLAIR-GG Virtual Platform builds its form for a service from the query
  # parameters of the service's OpenAPI document (dcat:endpointDescription).
  # Built from the tool's own definition, so it says only what the server
  # declares. That the tool is also offered through MCP is noted in x-mcp.
  #
  # Examples (Mcp::Tool.example), as UniProt's SPARQL description gives one:
  # the main example's value of each argument is that parameter's
  # schema.example (what the Virtual Platform pre-fills its form with), and
  # every example is listed, by name, in the parameter's examples.
  module ToolOpenapi
    module_function

    # +definition+ is one entry of a tools/list result (string or symbol keys).
    # +public_url+ is the server's public address, e.g. https://vp.linkeddata.systems.
    # +examples+ are the tool's example calls (Mcp::Tool.examples), main one first.
    # +bare_get+ is what a GET with no query string answers instead (Mcp::Tool.bare_get), said in the
    # description; only here, not in the tool's MCP description, since agents never send that GET.
    def document(definition, public_url:, server_version:, protocol_version:, examples: [], bare_get: nil)
      tool = stringify(definition)
      name = tool.fetch('name')
      schema = tool['inputSchema'] || { 'type' => 'object' }
      operations = { 'get' => get_operation(tool, name, schema, stringify(examples)) }
      {
        'openapi' => '3.0.3',
        'info' => info(tool, server_version, bare_get),
        'servers' => [{ 'url' => public_url.chomp('/') }],
        'paths' => { path(name) => operations },
        'x-mcp' => { 'server' => "#{public_url.chomp('/')}/mcp", 'tool' => name,
                     'protocolVersion' => protocol_version, 'annotations' => tool['annotations'] || {} }
      }
    end

    def path(name) = "/mcp/tools/#{name}"

    def info(tool, server_version, bare_get = nil)
      description = "#{tool['description']}\n\nThe same function is also offered to AI agents as the " \
                    "MCP tool \"#{tool['name']}\" (see x-mcp). Programs may also POST the arguments, " \
                    'as one JSON object, to the same address.'
      description += "\n\n#{bare_get}" if bare_get
      { 'title' => "Germplasm.NET tool: #{tool['name']}", 'version' => server_version, 'description' => description }
    end

    def get_operation(tool, name, schema, examples)
      required = schema['required'] || []
      parameters = (schema['properties'] || {}).map do |pname, pschema|
        parameter(pname, pschema, required, examples)
      end
      { 'operationId' => name, 'summary' => tool['title'] || name, 'parameters' => parameters,
        'responses' => responses }
    end

    # A list of plain values is a repeated parameter; anything holding
    # objects travels as JSON.
    def parameter(name, schema, required, examples)
      param = { 'name' => name, 'in' => 'query', 'required' => required.include?(name) }
      param['description'] = schema['description'] if schema['description']
      main = examples.first&.dig('arguments', name)
      listed = examples_of(name, examples)
      if json_valued?(schema)
        content = { 'schema' => with_example(schema, main) }.merge(listed)
        return param.merge('content' => { 'application/json' => content })
      end
      extra = schema['type'] == 'array' ? { 'style' => 'form', 'explode' => true } : {}
      param.merge(extra).merge(listed).merge('schema' => with_example(schema.except('description'), main))
    end

    # {"examples" => ...} for the example calls that give this argument, or {}.
    def examples_of(name, examples)
      using = examples.select { |e| e['arguments'].key?(name) }
      using.empty? ? {} : { 'examples' => named(using) { |e| e['arguments'][name] } }
    end

    def with_example(schema, value)
      value.nil? ? schema : schema.merge('example' => value)
    end

    # OpenAPI's named examples: {"<name>" => {"summary", "value"}}.
    def named(examples)
      examples.to_h do |e|
        [e['summary'].downcase.gsub(/[^a-z0-9]+/, '_').gsub(/\A_|_\z/, ''),
         { 'summary' => e['summary'], 'value' => yield(e) }]
      end
    end

    def json_valued?(schema)
      schema['type'] == 'object' ||
        (schema['type'] == 'array' && %w[object array].include?(schema.dig('items', 'type')))
    end

    def responses
      {
        '200' => { 'description' => "The tool's answer, as JSON.",
                   'content' => { 'application/json' => { 'schema' => { 'type' => 'object' } } } },
        '400' => { 'description' => 'A problem with the arguments; the error message says what would work.',
                   'content' => { 'application/json' => { 'schema' => error_schema } } },
        '503' => { 'description' => 'A data source the tool relies on is down or answered badly; the error ' \
                                    'message names it. Try again later.',
                   'content' => { 'application/json' => { 'schema' => error_schema } } }
      }
    end

    def error_schema = { 'type' => 'object', 'properties' => { 'error' => { 'type' => 'string' } } }

    def stringify(hash) = JSON.parse(JSON.generate(hash))
  end
end
