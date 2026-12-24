require_relative '../spec_helper'

# The protocol layer (core/server.rb, core/tool.rb) and its HTTP face
# (app.rb), with a throwaway tool so nothing here depends on a data source.
RSpec.describe Mcp::Server do
  let(:echo_tool) do
    Class.new(Mcp::Tool) do
      tool_name 'echo_for_spec'
      title 'Echo'
      summary 'Echoes its text.'
      param :text, type: 'string', required: true, description: 'what to echo'
      param :mode, type: 'string'

      def self.run(args)
        raise Mcp::ToolError, 'Mode must be loud or quiet.' if args['mode'] == 'bad'
        raise Mcp::SourceError, 'The echo service is down.' if args['mode'] == 'down'
        raise 'secret internal detail' if args['mode'] == 'crash'
        return Mcp::Result.new({ text: args['text'] }, [{ type: 'image', data: 'x', mimeType: 'image/png' }]) if
          args['mode'] == 'image'

        { echoed: args['text'] }
      end
    end
  end

  before { echo_tool }
  after { Mcp::Tool.registry.delete(echo_tool) }

  def rpc(method, params = nil, id: 1)
    message = { 'jsonrpc' => '2.0', 'id' => id, 'method' => method }
    message['params'] = params if params
    described_class.handle(message)
  end

  def call(arguments, name: 'echo_for_spec')
    rpc('tools/call', { 'name' => name, 'arguments' => arguments })[:result]
  end

  it 'agrees a protocol version the client asked for, and carries the instructions' do
    result = rpc('initialize', { 'protocolVersion' => '2025-03-26' })[:result]
    expect(result[:protocolVersion]).to eq('2025-03-26')
    expect(result[:serverInfo]).to eq(name: 'germplasm-net', version: File.read('VERSION').strip)
    expect(result[:instructions]).to include('Never invent data')
  end

  it 'offers its newest version to a client asking for one it does not know' do
    expect(rpc('initialize', { 'protocolVersion' => '1999-01-01' })[:result][:protocolVersion]).to eq('2025-06-18')
  end

  it 'lists each tool with summary first, its schema and read-only annotations' do
    tool = rpc('tools/list')[:result][:tools].find { |t| t[:name] == 'echo_for_spec' }
    expect(tool[:description]).to start_with('Echoes its text.')
    expect(tool[:inputSchema]).to eq(type: 'object', required: ['text'],
                                     properties: { 'text' => { type: 'string', description: 'what to echo' },
                                                   'mode' => { type: 'string' } })
    expect(tool[:annotations]).to include(readOnlyHint: true, openWorldHint: true, title: 'Echo')
  end

  it 'answers a call with a JSON text block, plus any extra blocks' do
    expect(call({ 'text' => 'hi' })).to eq(content: [{ type: 'text', text: '{"echoed":"hi"}' }], isError: false)
    expect(call({ 'text' => 'hi', 'mode' => 'image' })[:content].last).to include(type: 'image')
  end

  it 'reports missing arguments, caller errors and source errors as readable tool errors' do
    expect(call({})).to eq(content: [{ type: 'text', text: 'Error: Missing required argument(s): text.' }],
                           isError: true)
    expect(call({ 'text' => 'x', 'mode' => 'bad' })[:content].first[:text]).to eq('Error: Mode must be loud or quiet.')
    expect(call({ 'text' => 'x', 'mode' => 'down' })[:content].first[:text]).to eq('Error: The echo service is down.')
  end

  it 'hides internal details of an unexpected failure' do
    result = nil
    expect { result = call({ 'text' => 'x', 'mode' => 'crash' }) }.to output(/secret internal detail/).to_stderr
    expect(result[:isError]).to be(true)
    expect(result[:content].first[:text]).not_to include('secret')
  end

  it 'names the available tools when asked for an unknown one' do
    expect(call({}, name: 'nope')[:content].first[:text]).to include("Unknown tool 'nope'", 'echo_for_spec')
  end

  it 'answers notifications with nothing, unknown methods with an error, and batches with a list' do
    expect(described_class.handle({ 'jsonrpc' => '2.0', 'method' => 'notifications/initialized' })).to be_nil
    expect(rpc('nope')[:error][:code]).to eq(-32_601)
    batch = described_class.handle([{ 'jsonrpc' => '2.0', 'id' => 1, 'method' => 'ping' }, 'junk'])
    expect(batch.map { |r| r[:result] || r[:error][:code] }).to eq([{}, -32_600])
  end

  describe 'POST /mcp' do
    def post_rpc(body, headers = {})
      post '/mcp', body, { 'CONTENT_TYPE' => 'application/json' }.merge(headers)
    end

    it 'is open when no MCP_TOKEN is set' do
      post_rpc({ jsonrpc: '2.0', id: 7, method: 'ping' }.to_json)
      expect(last_response.status).to eq(200)
      expect(JSON.parse(last_response.body)).to eq('jsonrpc' => '2.0', 'id' => 7, 'result' => {})
    end

    it 'requires the bearer token when MCP_TOKEN is set' do
      ENV['MCP_TOKEN'] = 's3cret'
      post_rpc({ jsonrpc: '2.0', id: 1, method: 'ping' }.to_json)
      expect(last_response.status).to eq(401)
      post_rpc({ jsonrpc: '2.0', id: 1, method: 'ping' }.to_json, 'HTTP_AUTHORIZATION' => 'Bearer s3cret')
      expect(last_response.status).to eq(200)
    ensure
      ENV.delete('MCP_TOKEN')
    end

    it 'answers a notification with 202 and bad JSON with a parse error' do
      post_rpc({ jsonrpc: '2.0', method: 'notifications/initialized' }.to_json)
      expect(last_response.status).to eq(202)
      post_rpc('{not json')
      expect(last_response.status).to eq(400)
      expect(JSON.parse(last_response.body)['error']['code']).to eq(-32_700)
    end

    it 'answers a browser preflight and labels answers for browsers (CORS, for JupyterLite)' do
      options '/mcp', nil, { 'HTTP_ORIGIN' => 'https://notebooks.example.org',
                             'HTTP_ACCESS_CONTROL_REQUEST_METHOD' => 'POST' }
      expect(last_response.status).to eq(204)
      expect(last_response.headers).to include('Access-Control-Allow-Origin' => '*',
                                               'Access-Control-Allow-Methods' => 'POST, OPTIONS')
      expect(last_response.headers['Access-Control-Allow-Headers']).to include('Content-Type', 'Authorization')
      post_rpc({ jsonrpc: '2.0', id: 7, method: 'ping' }.to_json)
      expect(last_response.headers['Access-Control-Allow-Origin']).to eq('*')
    end

    it 'sends no CORS headers when MCP_CORS_ORIGIN is empty (a proxy adds them)' do
      with_env('MCP_CORS_ORIGIN' => '') do
        post_rpc({ jsonrpc: '2.0', id: 7, method: 'ping' }.to_json)
        expect(last_response.headers).not_to have_key('Access-Control-Allow-Origin')
      end
    end

    it 'refuses GET, which would open an event stream this server never uses' do
      get '/mcp'
      expect(last_response.status).to eq(405)
    end
  end

  it 'describes itself and its tools at /' do
    get '/'
    body = JSON.parse(last_response.body)
    expect(body).to include('name' => 'germplasm-net', 'mcp_endpoint' => '/mcp')
    expect(body['tools'].map { |t| t['name'] }).to include('wfo_name_match')
  end
end
