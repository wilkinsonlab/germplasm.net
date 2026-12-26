require 'json'
require_relative 'snapshot_cache'

# The MCP protocol layer. Adapted from CBGP-Databases (lib/mcp/tool.rb,
# lib/mcp/server.rb), keeping only what is protocol and convention: nothing
# here knows CBGP's forms or ontology, and nothing here knows a data source.
module Mcp
  # Raised by a tool for a problem the CALLER can fix (an empty list, a bad
  # date, an unknown name...). The message goes back to the model as the
  # tool's result, so it should say what was wrong AND what would work.
  class ToolError < StandardError; end

  # Raised when a data source is down or answered badly. The message goes
  # back to the model too, so it should name the source and say the problem
  # is on that side, not in the question.
  class SourceError < StandardError; end

  # What a tool returns when it has more to say than one JSON document:
  # +data+ is serialized as the usual text block, +blocks+ are extra MCP
  # content blocks (e.g. an image) appended after it.
  Result = Struct.new(:data, :blocks)

  # Base class of every tool. A subclass declares its contract with the
  # class macros below and implements +self.run(args)+; it is registered on
  # definition.
  #
  #   class Thing < Mcp::Tool
  #     tool_name 'thing'
  #     title     'Thing finder'
  #     summary   'One line, <= 140 characters: what it does and when to use it.'
  #     description 'The rest: parameters, output, one worked example.'
  #     param :names, type: 'array', items: { type: 'string' }, required: true, description: '...'
  #     def self.run(args) = { ... }
  #   end
  class Tool
    SUMMARY_MAX = 140

    # Every tool reads; most reach services on the open web. A tool that
    # stores files (provenance in the LDP) overrides readOnlyHint.
    DEFAULT_ANNOTATIONS = { readOnlyHint: true, destructiveHint: false, idempotentHint: true,
                            openWorldHint: true }.freeze

    class << self
      def registry
        Tool.instance_variable_get(:@registry) || Tool.instance_variable_set(:@registry, [])
      end

      def inherited(subclass)
        super
        Tool.registry << subclass
      end

      def tool_name(name = nil)
        name ? @tool_name = name : @tool_name
      end

      # A few words naming the tool for a person (MCP "title").
      def title(text = nil)
        text ? @title = text.strip : @title
      end

      # One self-contained sentence (<= SUMMARY_MAX characters) saying what
      # the tool does and when to use it. Always the FIRST line of the
      # published description: a client that shortens descriptions, or a
      # small model choosing among many tools, still gets the point.
      def summary(text = nil)
        text ? @summary = text.strip : @summary
      end

      # Everything after the summary: when not to use it, the parameters,
      # the output, an example. Rules for every tool go in Mcp::INSTRUCTIONS.
      def description(text = nil)
        text ? @description = text.strip : @description
      end

      def full_description
        [summary, description].compact.reject(&:empty?).join("\n\n")
      end

      def annotations(**overrides)
        @annotations = DEFAULT_ANNOTATIONS.merge(overrides) unless overrides.empty?
        @annotations || DEFAULT_ANNOTATIONS
      end

      def params
        @params ||= {}
      end

      # +required: true+ makes the parameter mandatory. Everything else is
      # its JSON schema, where per-parameter guidance belongs.
      def param(name, required: false, **schema)
        params[name.to_s] = { schema: schema, required: required }
      end

      def input_schema
        { type: 'object', properties: params.transform_values { |p| p[:schema] },
          required: params.select { |_, p| p[:required] }.keys }
      end

      # One complete call that works as given, for the people and programs
      # that use the tool as a web service: the examples of its OpenAPI
      # document (see Mcp::ToolOpenapi). The FIRST example is the main one:
      # forms such as the Virtual Platform's are filled in with its values,
      # so they must make sense together. Give a second example to show
      # arguments the first cannot use with it (e.g. a circle, not places).
      # Not sent through MCP: the descriptions' "e.g." serve the model.
      def example(summary, **arguments)
        examples << { 'summary' => summary, 'arguments' => JSON.parse(JSON.generate(arguments)) }
      end

      def examples
        @examples ||= []
      end

      def definition
        { name: tool_name, title: title, description: full_description, inputSchema: input_schema,
          annotations: annotations.merge(title: title) }
      end

      # False when the tool cannot work on this deployment (e.g. a missing
      # access token). It is then left out of tools/list and cannot be
      # called, rather than offered to the model and failing every time.
      def available?
        true
      end

      def available
        registry.select(&:available?)
      end

      def find(name)
        available.find { |t| t.tool_name == name }
      end

      # Runs the tool for one MCP request and returns MCP content blocks.
      def invoke(args)
        outcome = call(args)
        [{ type: 'text', text: JSON.generate(outcome.data) }] + Array(outcome.blocks)
      end

      # Runs the tool and returns its Result: the same checks for every way
      # in (MCP tools/call, or the tool's own web address, /mcp/tools/<name>).
      def call(args)
        args = {} unless args.is_a?(Hash)
        missing = params.select { |name, p| p[:required] && blank?(args[name]) }.keys
        raise ToolError, "Missing required argument(s): #{missing.join(', ')}." unless missing.empty?

        return Result.new(snapshot(args), []) if saves_snapshots?

        outcome = run(args)
        outcome.is_a?(Result) ? outcome : Result.new(outcome, [])
      end

      # A tool that saves files (readOnlyHint false) answers with a dated
      # snapshot, reused for repeats within a short window (SnapshotCache).
      def saves_snapshots?
        annotations[:readOnlyHint] == false
      end

      # For a tool whose call with no arguments is costly (elc_map: minutes of
      # server time), what a GET of its web address with NO query string at
      # all answers instead of running it: that request is how the FDP
      # Index (a plain GET of dcat:endpointURL, 15 s timeout) and web
      # crawlers check that the address is alive (found 2026-12-26: each
      # harvest after a restart made the default ELC map). Any query string,
      # even one empty parameter, runs the tool; so do POST and MCP. A
      # form's call always has one (the Virtual Platform sends every field).
      # With +message+, sets it; without, returns the answer (nil: run as usual).
      def bare_get(message = nil)
        return @bare_get = message if message
        return nil unless @bare_get

        { status: 'no_parameters', message: @bare_get }
      end

      # How long (seconds) a saved snapshot answers repeats of the same call.
      # A tool over fast-changing data sets a short window, or 0 for none.
      def snapshot_window(seconds = nil)
        seconds ? @snapshot_window = seconds : (@snapshot_window || SnapshotCache::DEFAULT_WINDOW)
      end

      def snapshot(args)
        SnapshotCache.fetch(SnapshotCache.key_for(tool_name, args), window: snapshot_window) do
          outcome = run(args)
          outcome.is_a?(Result) ? outcome.data : outcome
        end
      end

      def blank?(value)
        value.nil? || (value.respond_to?(:empty?) && value.empty?) || (value.is_a?(String) && value.strip.empty?)
      end

      def run(_args)
        raise NotImplementedError, "#{name} must implement run"
      end
    end
  end
end
