require_relative '../spec_helper'
require_relative '../../core/tool_openapi'

# Each tool's OpenAPI document is the dcat:endpointDescription of its own DCAT
# record (Germplasm-NET/germplasm-net-tools). It must describe exactly the
# call the server answers at /mcp/tools/<name>, for every real tool.
RSpec.describe Mcp::ToolOpenapi do
  real_tools = Mcp::Tool.registry.reject { |t| t.name.nil? }

  def doc_for(tool, url = 'https://vp.linkeddata.systems')
    described_class.document(tool.definition, public_url: url, server_version: '9.9.9',
                                              protocol_version: '2025-06-18')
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

      it 'offers POST exactly when an argument holds objects' do
        holds_objects = schema['properties'].values.any? do |s|
          s['type'] == 'object' || (s['type'] == 'array' && s.dig('items', 'type') == 'object')
        end
        expect(doc.dig('paths', path).key?('post')).to eq(holds_objects)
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

  it 'keeps a non-default port in the server address' do
    expect(doc_for(real_tools.first, 'http://localhost:4568/')['servers']).to eq([{ 'url' => 'http://localhost:4568' }])
  end
end
