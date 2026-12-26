require 'json'
require 'rack/utils'
require 'sinatra/base'
require_relative 'germplasm_net'
require_relative 'core/query_arguments'
require_relative 'core/tool_routes'
require_relative 'maps/routes'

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
                  tools: Mcp::Tool.available.map do |t|
                    { name: t.tool_name, title: t.title, summary: t.summary, url: "/mcp/tools/#{t.tool_name}" }
                  end)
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

  # Every tool is also a plain web service at its own address, so it can be
  # registered and called as a data service of its own (one DCAT record and
  # one dct:type per tool, in Germplasm-NET/germplasm-net-tools); MCP is the
  # way in for AI chat. GET takes the arguments as query parameters (see
  # Mcp::QueryArguments); POST takes them as a JSON object. The answer is the
  # tool's JSON, exactly what tools/call returns as its text. Same token rule
  # as /mcp. Under /mcp/ so the vps80 proxy, which routes /mcp, needs nothing.
  TOOL_PATH = %r{/mcp/tools/([a-z][a-z0-9_]*)/?}

  before TOOL_PATH do
    # Answers are dated snapshots, not pages to index (see SnapshotCache).
    headers 'X-Robots-Tag' => 'noindex, nofollow'
    origin = App.cors_origin
    unless origin.empty?
      headers 'Access-Control-Allow-Origin' => origin, 'Access-Control-Allow-Methods' => 'GET, POST, OPTIONS',
              'Access-Control-Allow-Headers' => CORS_HEADERS, 'Access-Control-Max-Age' => '86400'
    end
  end

  options TOOL_PATH do
    status 204
    body ''
  end

  get TOOL_PATH do |name|
    tool = known_tool(name)
    bare = request.query_string.empty? && tool.bare_get # a liveness check (see Mcp::Tool.bare_get)
    if bare
      JSON.generate(bare)
    else
      run_tool(tool) { Mcp::QueryArguments.parse(request.query_string, tool.input_schema) }
    end
  end

  post TOOL_PATH do |name|
    tool = known_tool(name)
    run_tool(tool) do
      args = JSON.parse(request.body.read.then { |b| b.strip.empty? ? '{}' : b })
      raise Mcp::ToolError, 'The request body must be a JSON object of arguments.' unless args.is_a?(Hash)

      args
    rescue JSON::ParserError
      raise Mcp::ToolError, 'The request body must be a JSON object of arguments.'
    end
  end

  # Streamable HTTP lets a client open an event stream with GET; this server
  # never pushes anything, so say so plainly (clients then use POST only).
  get('/mcp') { halt 405, { 'Allow' => 'POST' }, 'MCP over POST only' }

  helpers Mcp::ToolRoutes

  # Map pages of saved results (unit_coverage, assign_units, elc_map), for
  # people in a browser: /mcp/maps/<key> (see maps/routes.rb).
  register Maps::Routes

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
