require 'json'
require 'rack/utils'
require 'sinatra/base'
require_relative 'germplasm_net'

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
                  tools: Mcp::Tool.available.map { |t| { name: t.tool_name, title: t.title, summary: t.summary } })
  end

  # CORS, so notebooks running in the browser (JupyterLite, as the
  # FLAIR-GG analysis notebooks do) can call the tools. It adds no exposure:
  # the endpoint is already open to any program, browsers send no
  # credentials with a "*" origin, and a token, if set, is still required.
  # MCP_CORS_ORIGIN: default "*"; set it to one origin to narrow it, or to
  # an empty value to send no CORS headers (e.g. when a proxy adds them:
  # two Access-Control-Allow-Origin headers make browsers refuse).
  CORS_HEADERS = 'Content-Type, Authorization, Accept, Mcp-Session-Id, Mcp-Protocol-Version'.freeze

  def self.cors_origin
    ENV.fetch('MCP_CORS_ORIGIN', '*').strip
  end

  before '/mcp' do
    origin = App.cors_origin
    unless origin.empty?
      headers 'Access-Control-Allow-Origin' => origin, 'Access-Control-Allow-Methods' => 'POST, OPTIONS',
              'Access-Control-Allow-Headers' => CORS_HEADERS, 'Access-Control-Max-Age' => '86400'
    end
  end

  # The browser's preflight question: may this page POST JSON here?
  options '/mcp' do
    status 204
    body ''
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

  # collection_timing's chart. The counts travel in the +d+ parameter
  # (compressed JSON, see GermplasmBankUtilities::Chart.url), so nothing is
  # stored and the link keeps working. They are validated (known rows, 13
  # bounded integers each) before drawing.
  get '/charts/collection-timing.svg' do
    svg_chart(GermplasmBankUtilities::Chart.decode(params['d']))
  rescue ArgumentError => e
    halt 400, { 'Content-Type' => 'text/plain' }, e.message
  end

  # The same chart for an answer saved in the LDP, by its key: the short
  # link the tool returns when the save worked.
  get %r{/charts/collection-timing/(\h{8}-\h{4}-\h{4}-\h{4}-\h{12})\.svg} do |key|
    answer = GermplasmBankUtilities::Publication.saved_answer(key)
    svg_chart(GermplasmBankUtilities::Chart.from_answer(answer))
  rescue Http::Error => e
    raise unless e.status == 404

    halt 404, { 'Content-Type' => 'text/plain' }, 'no saved answer under this key'
  rescue ArgumentError, JSON::ParserError => e
    halt 400, { 'Content-Type' => 'text/plain' }, e.message
  end

  # Streamable HTTP lets a client open an event stream with GET; this server
  # never pushes anything, so say so plainly (clients then use POST only).
  get('/mcp') { halt 405, { 'Allow' => 'POST' }, 'MCP over POST only' }

  helpers do
    def svg_chart(data)
      content_type 'image/svg+xml'
      cache_control :public, max_age: 86_400 # a chart's data never change
      GermplasmBankUtilities::ChartSvg.render(data)
    end

    # True when no MCP_TOKEN is set, or the request carries it.
    def authorized?
      token = ENV['MCP_TOKEN'].to_s.strip
      return true if token.empty?

      Rack::Utils.secure_compare(request.env['HTTP_AUTHORIZATION'].to_s.sub(/\ABearer\s+/i, ''), token)
    end
  end
end
