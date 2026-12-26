require_relative '../spec_helper'
require_relative '../../core/tool_openapi'
require_relative '../../core/query_arguments'

# Each tool's OpenAPI document is the dcat:endpointDescription of its own DCAT
# record (Germplasm-NET/germplasm-net-tools). It must describe exactly the
# call the server answers at /mcp/tools/<name>, for every real tool.
RSpec.describe Mcp::ToolOpenapi do
  real_tools = Mcp::Tool.registry.reject { |t| t.name.nil? }

  def doc_for(tool, url = 'https://vp.linkeddata.systems')
    described_class.document(tool.definition, public_url: url, server_version: '9.9.9',
                                              protocol_version: '2025-06-18', examples: tool.examples)
  end

  real_tools.each do |tool|
    describe tool.tool_name do
      let(:doc) { doc_for(tool) }
      let(:path) { "/mcp/tools/#{tool.tool_name}" }
      let(:get) { doc.dig('paths', path, 'get') }
      let(:schema) { JSON.parse(JSON.generate(tool.definition[:inputSchema])) }

      it "is OpenAPI 3.0 with a GET at the tool's own address" do
        expect(doc['openapi']).to eq('3.0.3')
        expect(doc['servers']).to eq([{ 'url' => 'https://vp.linkeddata.systems' }])
        expect(doc['paths'].keys).to eq([path])
        expect(get['operationId']).to eq(tool.tool_name)
      end

      it 'has one query parameter per argument, required as in the tool' do
        params = get['parameters']
        expect(params.map { |p| p['name'] }).to eq(schema['properties'].keys)
        expect(params.select { |p| p['required'] }.map { |p| p['name'] }).to match_array(schema['required'])
        expect(params.map { |p| p['in'] }.uniq - ['query']).to be_empty
      end

      # Mark, 2026-12-24: the VP's form should show one field per argument,
      # not a second, JSON way in. POST still works; the description says so.
      it 'describes only the GET, and says in words that POST also works' do
        expect(doc.dig('paths', path).keys).to eq(['get'])
        expect(doc.dig('info', 'description')).to include('POST the arguments')
      end

      # Mark, 2026-12-24: "be very polite to our users", as UniProt's SPARQL
      # description is, with an example of a valid input.
      it 'gives a working example call for every argument' do
        examples = tool.examples
        expect(examples).not_to be_empty unless schema['properties'].empty?
        examples.each do |example|
          expect(example['arguments'].keys - schema['properties'].keys).to be_empty
          expect(schema['required'] - example['arguments'].keys).to be_empty
        end
        expect(schema['properties'].keys - examples.flat_map { |e| e['arguments'].keys }).to be_empty
      end

      it 'puts the main example in each parameter schema and every example in its examples' do
        main = tool.examples.first&.fetch('arguments') || {}
        get['parameters'].each do |param|
          where = param['content'] ? param.dig('content', 'application/json') : param
          example_schema = param['content'] ? where['schema'] : param['schema']
          expect(example_schema['example']).to eq(main[param['name']])
          values = (where['examples'] || {}).values.map { |e| e['value'] }
          expect(values).to eq(tool.examples.filter_map { |e| e['arguments'][param['name']] })
        end
      end

      it 'takes each example back as a form would send it, one field per argument' do
        tool.examples.each do |example|
          form = example['arguments'].transform_values { |v| v.is_a?(String) ? v : JSON.generate(v) }
          query = URI.encode_www_form(form.merge('unused' => ''))
          expect(Mcp::QueryArguments.parse(query, tool.input_schema)).to eq(example['arguments'])
        end
      end

      it 'names the MCP tool and server it is also offered as' do
        expect(doc['x-mcp']).to include('server' => 'https://vp.linkeddata.systems/mcp', 'tool' => tool.tool_name,
                                        'protocolVersion' => '2025-06-18')
        expect(doc.dig('info', 'version')).to eq('9.9.9')
      end
    end
  end

  it 'describes a list of plain values as a repeated parameter, and a list of objects as JSON' do
    places = doc_for(Mcp::Tool.find('collection_timing')).dig('paths', '/mcp/tools/collection_timing', 'get',
                                                              'parameters').find { |p| p['name'] == 'places' }
    expect(places).to include('style' => 'form', 'explode' => true)
    points = doc_for(Mcp::Tool.find('assign_units')).dig('paths', '/mcp/tools/assign_units', 'get',
                                                         'parameters').find { |p| p['name'] == 'points' }
    expect(points['content'].keys).to eq(['application/json'])
  end

  it 'leaves the examples out of the MCP definition, whose descriptions serve the model' do
    expect(JSON.generate(Mcp::Tool.find('map_layers').definition)).not_to include('Province maps around Madrid')
  end

  it 'says what a GET with no parameters answers, for elc_map, in its document and not in its MCP description' do
    elc = Mcp::Tool.find('elc_map')
    doc = described_class.document(elc.definition, public_url: 'https://x.test', server_version: '9.9.9',
                                                   protocol_version: '2025-06-18', bare_get: elc.bare_get[:message])
    expect(doc.dig('info', 'description')).to end_with(elc.bare_get[:message])
    expect(JSON.generate(elc.definition)).not_to include('makes no map')
  end

  it 'keeps a non-default port in the server address' do
    expect(doc_for(real_tools.first, 'http://localhost:4568/')['servers']).to eq([{ 'url' => 'http://localhost:4568' }])
  end
end
