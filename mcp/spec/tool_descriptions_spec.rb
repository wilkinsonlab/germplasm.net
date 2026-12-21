require_relative 'spec_helper'

# Descriptions are behaviour: a small model chooses tools by them. These
# rules hold for every real tool (lib/mcp/tools/).
RSpec.describe 'tool descriptions' do
  tool_files = Dir[File.join(__dir__, '..', 'lib', 'mcp', 'tools', '*.rb')]
  real_tools = Mcp::Tool.registry.select { |t| t.name&.start_with?('Mcp::Tools::') }

  it 'covers every tool file (one tool per file)' do
    expect(real_tools.size).to eq(tool_files.size)
  end

  real_tools.each do |tool|
    describe tool.tool_name do
      it 'has a snake_case name, short enough for a client prefix like mcp_<server>_' do
        expect(tool.tool_name).to match(/\A[a-z][a-z0-9_]{2,40}\z/)
      end

      it "has a title and a one-line summary of at most #{Mcp::Tool::SUMMARY_MAX} characters" do
        expect(tool.title.to_s).not_to be_empty
        expect(tool.summary).not_to include("\n")
        expect(tool.summary.length).to be <= Mcp::Tool::SUMMARY_MAX
      end

      it 'describes every parameter in its schema' do
        tool.params.each_value { |p| expect(p[:schema][:description].to_s).not_to be_empty }
      end
    end
  end
end
