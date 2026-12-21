require 'json'
require 'rack/utils'
require 'sinatra/base'
require_relative 'lib/germplasm_net'

# The HTTP face of the MCP server: one JSON-RPC endpoint, POST /mcp.
#
# Access: if MCP_TOKEN is set, every call must carry it as a bearer token
# (for agents such as Hermes). If it is not set, the endpoint is open, as
# the FLAIR-GG VP's MCP endpoint is: the tools read public data, and
# Claude.ai connectors cannot send a fixed bearer token.
class App < Sinatra::Base
  set :show_exceptions, false
  set :raise_errors, false

  # What is here, for a person or a health check (not part of MCP).
  get '/' do
    content_type :json
    JSON.generate(name: Mcp::Server::SERVER_INFO[:name], version: Mcp::Server::VERSION, mcp_endpoint: '/mcp',
                  tools: Mcp::Tool.registry.map { |t| { name: t.tool_name, title: t.title, summary: t.summary } })
  end

  post '/mcp' do
    content_type :json
    halt 401, JSON.generate(error: 'Missing or invalid bearer token') unless authorized?

    payload = begin
      JSON.parse(request.body.read)
    rescue JSON::ParserError
      halt 400, JSON.generate(Mcp::Server.error_response(nil, Mcp::Server::PARSE_ERROR, 'Invalid JSON'))
    end

    response = Mcp::Server.handle(payload)
    if response.nil?
      status 202
      body ''
    else
      JSON.generate(response)
    end
  end

  # Streamable HTTP lets a client open an event stream with GET; this server
  # never pushes anything, so say so plainly (clients then use POST only).
  get('/mcp') { halt 405, { 'Allow' => 'POST' }, 'MCP over POST only' }

  helpers do
    # True when no MCP_TOKEN is set, or the request carries it.
    def authorized?
      token = ENV['MCP_TOKEN'].to_s.strip
      return true if token.empty?

      Rack::Utils.secure_compare(request.env['HTTP_AUTHORIZATION'].to_s.sub(/\ABearer\s+/i, ''), token)
    end
  end
end
