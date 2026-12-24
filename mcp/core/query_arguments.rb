require 'json'
require 'rack/utils'
require_relative 'tool'

module Mcp
  # Turns a query string (GET /mcp/tools/<name>?...) into a tool's arguments,
  # typed by the tool's own inputSchema, so a tool can be called as a plain
  # web service, not only through MCP.
  #
  # - string, integer, number, boolean: the value as written ("40.5", "true").
  # - array of plain values: repeat the parameter (names=A&names=B), the
  #   OpenAPI default for query arrays (style form, explode true); commas are
  #   left alone, because names and places may contain them. A single value
  #   that is a JSON array is also taken (names=["A","B"]): a form, such as
  #   the Virtual Platform's, sends each field once.
  # - array of objects, or an object: the value is JSON (points=[{...}]).
  # An empty value counts as not given: a form sends its empty fields too.
  # Unknown parameters are ignored, as tools/call ignores unknown arguments.
  module QueryArguments
    module_function

    def parse(query_string, input_schema)
      raw = Rack::Utils.parse_query(query_string.to_s)
      properties = input_schema[:properties] || {}
      properties.each_with_object({}) do |(name, schema), args|
        next if blank?(raw[name])

        args[name] = convert(name, raw[name], schema)
      end
    end

    def convert(name, value, schema)
      case schema[:type]
      when 'array' then array(name, value, schema[:items] || {})
      when 'object' then json(name, single(value))
      else scalar(name, single(value), schema[:type])
      end
    end

    def array(name, value, items)
      values = Array(value).reject { |v| v.strip.empty? }
      return json(name, values.first) if %w[object array].include?(items[:type])

      values = json_list(name, values.first) if values.size == 1 && values.first.lstrip.start_with?('[')
      values.map { |v| scalar(name, v.to_s, items[:type]) }
    end

    def json_list(name, value)
      list = json(name, value)
      return list.compact if list.is_a?(Array)

      raise ToolError, "Parameter #{name} must be a JSON list, e.g. #{name}=[...], or repeated."
    end

    def blank?(value) = value.nil? || Array(value).all? { |v| v.strip.empty? }

    def scalar(name, value, type)
      case type
      when 'integer' then Integer(value, 10)
      when 'number' then Float(value)
      when 'boolean' then boolean(name, value)
      else value
      end
    rescue ArgumentError, TypeError
      raise ToolError, "Parameter #{name} must be a #{type}, not #{value.inspect}."
    end

    def boolean(name, value)
      return true if value == 'true'
      return false if value == 'false'

      raise ToolError, "Parameter #{name} must be true or false, not #{value.inspect}."
    end

    def json(name, value)
      JSON.parse(value.to_s)
    rescue JSON::ParserError
      raise ToolError, "Parameter #{name} must be JSON, e.g. #{name}=[{...}]."
    end

    # A repeated single-valued parameter keeps its last value.
    def single(value) = value.is_a?(Array) ? value.last : value
  end
end
