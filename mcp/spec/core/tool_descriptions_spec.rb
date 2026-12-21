require_relative '../spec_helper'

# Descriptions are behaviour: a small model chooses tools by them. These
# rules hold for every real tool, in every source folder.
RSpec.describe 'tool descriptions' do
  real_tools = Mcp::Tool.registry.reject { |t| t.name.nil? } # specs register anonymous tools

  it 'has every source loaded and at least one tool' do
    expect(SOURCES).to include('wfo', 'flair_gg')
    expect(real_tools.map(&:tool_name)).to include('wfo_name_match', 'species_location')
  end

  it 'has unique tool names' do
    expect(real_tools.map(&:tool_name).uniq.size).to eq(real_tools.size)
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
