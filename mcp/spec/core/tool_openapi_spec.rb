require_relative '../spec_helper'
require_relative '../../core/tool_openapi'

# Each tool's OpenAPI document is the dcat:endpointDescription of its own DCAT
# record (Germplasm-NET/germplasm-net-tools). It must describe exactly the
# call the server answers, for every real tool.
RSpec.describe Mcp::ToolOpenapi do
  endpoint = 'https://vp.linkeddata.systems/mcp'
  real_tools = Mcp::Tool.registry.reject { |t| t.name.nil? }

  def doc_for(tool, endpoint)
    described_class.document(tool.definition, endpoint_url: endpoint, server_version: '9.9.9',
                                              protocol_version: '2025-06-18')
  end

  real_tools.each do |tool|
    describe tool.tool_name do
      let(:doc) { doc_for(tool, endpoint) }
      let(:schema) { doc.dig('paths', '/mcp', 'post', 'requestBody', 'content', 'application/json', 'schema') }

      it 'is OpenAPI 3.0 with one POST at the server address' do
        expect(doc['openapi']).to eq('3.0.3')
        expect(doc['servers']).to eq([{ 'url' => 'https://vp.linkeddata.systems' }])
        expect(doc['paths'].keys).to eq(['/mcp'])
        expect(doc.dig('paths', '/mcp', 'post', 'operationId')).to eq(tool.tool_name)
      end

      it 'fixes the JSON-RPC method and the tool name' do
        expect(schema.dig('properties', 'method', 'enum')).to eq(['tools/call'])
        expect(schema.dig('properties', 'params', 'properties', 'name', 'enum')).to eq([tool.tool_name])
      end

      it "takes the tool's own inputSchema as its arguments" do
        arguments = schema.dig('properties', 'params', 'properties', 'arguments')
        expect(arguments).to eq(JSON.parse(JSON.generate(tool.definition[:inputSchema])))
      end

      it 'names the tool and its protocol version for MCP clients' do
        expect(doc['x-mcp']).to include('tool' => tool.tool_name, 'protocolVersion' => '2025-06-18')
        expect(doc.dig('info', 'version')).to eq('9.9.9')
      end
    end
  end

  it 'keeps a non-default port in the server address' do
    tool = real_tools.first
    doc = described_class.document(tool.definition, endpoint_url: 'http://localhost:4568/mcp',
                                                    server_version: '0', protocol_version: '2025-06-18')
    expect(doc['servers']).to eq([{ 'url' => 'http://localhost:4568' }])
  end
end
