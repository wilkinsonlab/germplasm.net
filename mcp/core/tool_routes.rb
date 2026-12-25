require 'json'
require_relative 'tool'

module Mcp
  # Sinatra helpers behind GET and POST /mcp/tools/<name> (app.rb): every tool
  # is also a plain web service of its own. Kept apart from app.rb so each way
  # in stays small; they use the app's +authorized?+ check.
  module ToolRoutes
    def known_tool(name)
      content_type :json
      halt 401, JSON.generate(error: 'Missing or invalid bearer token') unless authorized?
      tool = Mcp::Tool.find(name)
      return tool if tool

      halt 404, JSON.generate(error: "Unknown tool '#{name}'.", tools: Mcp::Tool.available.map(&:tool_name))
    end

    # Status codes say whose problem it is: 400 the caller's (the message
    # says what would work), 503 a data source's, 500 ours (no details).
    # Not 502 for a source, though it fits: Cloudflare, in front of
    # production, replaces an origin's 502 (and 504) with its own page, so
    # the message saying which source failed would never reach the caller
    # (found 2026-12-25). It passes 503 through.
    def run_tool(tool)
      args = yield
      JSON.generate(tool.call(args).data)
    rescue Mcp::ToolError, ArgumentError => e
      warn "[REST] #{tool.tool_name} rejected: #{e.class}"
      halt 400, JSON.generate(error: e.message)
    rescue Mcp::SourceError => e
      warn "[REST] #{tool.tool_name} source error"
      halt 503, JSON.generate(error: e.message)
    rescue StandardError => e
      warn "[REST] #{tool.tool_name} failed: #{e.class}: #{e.message}\n#{e.backtrace.first(5).join("\n")}"
      halt 500, JSON.generate(error: 'The tool failed unexpectedly on the server.')
    end
  end
end
