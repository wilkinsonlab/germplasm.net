require_relative '../spec_helper'

# Every tool is also a plain web service at /mcp/tools/<name> (app.rb), so it
# can be a data service of its own. Arguments come from the query string,
# typed by the tool's schema (core/query_arguments.rb), or as a JSON body.
RSpec.describe 'GET and POST /mcp/tools/<name>' do
  include RSpecMixin

  let(:typed_tool) do
    Class.new(Mcp::Tool) do
      tool_name 'typed_for_spec'
      title 'Typed'
      summary 'Echoes its typed arguments.'
      param :text, type: 'string', required: true, description: 'text'
      param :count, type: 'integer', description: 'count'
      param :ratio, type: 'number', description: 'ratio'
      param :flag, type: 'boolean', description: 'flag'
      param :names, type: 'array', items: { type: 'string' }, description: 'names'
      param :box, type: 'array', items: { type: 'number' }, description: 'box'
      param :points, type: 'array', items: { type: 'object' }, description: 'points'

      def self.run(args)
        raise Mcp::ToolError, 'Text must not be "bad".' if args['text'] == 'bad'
        raise Mcp::SourceError, 'The echo service is down.' if args['text'] == 'down'
        raise 'secret internal detail' if args['text'] == 'crash'

        { got: args }
      end
    end
  end

  before { typed_tool }
  after { Mcp::Tool.registry.delete(typed_tool) }

  def answer = JSON.parse(last_response.body)

  it 'types query parameters by the schema, repeated parameters as lists' do
    get '/mcp/tools/typed_for_spec?text=a,b&count=3&ratio=0.5&flag=true&names=Papaver+rhoeas&names=Eruca,+x' \
        '&box=-4&box=40.5&points=%5B%7B%22lat%22%3A1%7D%5D&unknown=1'
    expect(last_response.status).to eq(200)
    expect(last_response.content_type).to start_with('application/json')
    expect(answer['got']).to eq('text' => 'a,b', 'count' => 3, 'ratio' => 0.5, 'flag' => true,
                                'names' => ['Papaver rhoeas', 'Eruca, x'], 'box' => [-4.0, 40.5],
                                'points' => [{ 'lat' => 1 }])
  end

  # The FLAIR-GG Virtual Platform's form sends every field once, empty or not.
  it 'takes what a form sends: empty fields as not given, a list as one JSON array' do
    get '/mcp/tools/typed_for_spec?text=a&count=&ratio=&flag=&points=' \
        '&names=%5B%22Papaver+rhoeas%22%2C+%22Eruca%2C+x%22%5D&box=%5B-4%2C+40.5%5D'
    expect(last_response.status).to eq(200)
    expect(answer['got']).to eq('text' => 'a', 'names' => ['Papaver rhoeas', 'Eruca, x'], 'box' => [-4.0, 40.5])
    get '/mcp/tools/typed_for_spec?text=a&box=%5B-4%2C+40.5'
    expect([last_response.status, answer['error']]).to eq([400, 'Parameter box must be JSON, e.g. box=[{...}].'])
    get '/mcp/tools/typed_for_spec?text=a&box=%5B%22x%22%5D'
    expect([last_response.status, answer['error']]).to eq([400, 'Parameter box must be a number, not "x".'])
  end

  it 'takes the arguments as a JSON object by POST' do
    post '/mcp/tools/typed_for_spec', JSON.generate(text: 'hi', points: [{ lat: 1 }]),
         'CONTENT_TYPE' => 'application/json'
    expect(last_response.status).to eq(200)
    expect(answer['got']).to eq('text' => 'hi', 'points' => [{ 'lat' => 1 }])
  end

  it "answers 400 with the tool's own message for the caller's mistakes" do
    get '/mcp/tools/typed_for_spec'
    expect([last_response.status, answer['error']]).to eq([400, 'Missing required argument(s): text.'])
    get '/mcp/tools/typed_for_spec?text=x&count=many'
    expect([last_response.status, answer['error']]).to eq([400, 'Parameter count must be a integer, not "many".'])
    get '/mcp/tools/typed_for_spec?text=bad'
    expect([last_response.status, answer['error']]).to eq([400, 'Text must not be "bad".'])
    post '/mcp/tools/typed_for_spec', '[1]', 'CONTENT_TYPE' => 'application/json'
    expect(last_response.status).to eq(400)
  end

  it 'answers 503 when a source is down (Cloudflare passes it through), and 500 without details when the tool fails' do
    get '/mcp/tools/typed_for_spec?text=down'
    expect([last_response.status, answer['error']]).to eq([503, 'The echo service is down.'])
    get '/mcp/tools/typed_for_spec?text=crash'
    expect(last_response.status).to eq(500)
    expect(last_response.body).not_to include('secret')
  end

  it 'answers 404 for an unknown tool, naming the tools there are' do
    get '/mcp/tools/no_such_tool'
    expect(last_response.status).to eq(404)
    expect(answer['tools']).to include('typed_for_spec')
  end

  it 'requires the bearer token when MCP_TOKEN is set' do
    with_env('MCP_TOKEN' => 's3cret') do
      get '/mcp/tools/typed_for_spec?text=x'
      expect(last_response.status).to eq(401)
      get '/mcp/tools/typed_for_spec?text=x', {}, 'HTTP_AUTHORIZATION' => 'Bearer s3cret'
      expect(last_response.status).to eq(200)
    end
  end

  it 'answers a browser preflight, and sends no CORS headers when MCP_CORS_ORIGIN is empty' do
    options '/mcp/tools/typed_for_spec'
    expect(last_response.status).to eq(204)
    expect(last_response.headers['Access-Control-Allow-Methods']).to eq('GET, POST, OPTIONS')
    with_env('MCP_CORS_ORIGIN' => '') do
      get '/mcp/tools/typed_for_spec?text=x'
      expect(last_response.headers).not_to have_key('Access-Control-Allow-Origin')
    end
  end

  it 'runs a tool on a GET with no query string, unless the tool says what to answer instead' do
    get '/mcp/tools/typed_for_spec'
    expect([last_response.status, answer['error']]).to eq([400, 'Missing required argument(s): text.'])
    typed_tool.bare_get 'Give text.'
    get '/mcp/tools/typed_for_spec'
    expect([last_response.status, answer]).to eq([200, { 'status' => 'no_parameters', 'message' => 'Give text.' }])
    get '/mcp/tools/typed_for_spec?text=a'
    expect(answer['got']).to eq('text' => 'a')
  end

  it "lists each tool's own address at /" do
    get '/'
    expect(answer['tools'].find { |t| t['name'] == 'typed_for_spec' }['url']).to eq('/mcp/tools/typed_for_spec')
  end
end
