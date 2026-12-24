require_relative '../spec_helper'

# Tools that save files answer with dated snapshots, reused for repeats within
# a short window (core/snapshot_cache.rb), through MCP and the web address alike.
RSpec.describe Mcp::SnapshotCache do
  let(:saves) { [] }
  let(:saving_tool) do
    calls = saves
    Class.new(Mcp::Tool) do
      tool_name 'saving_for_spec'
      title 'Saving'
      summary 'Saves a snapshot.'
      annotations readOnlyHint: false, idempotentHint: false
      param :name, type: 'string', required: true, description: 'name'
      param :fail_save, type: 'boolean', description: 'fail'

      define_singleton_method(:run) do |args|
        calls << args
        files = args['fail_save'] ? { 'error' => 'LDP down' } : { 'key' => "key-#{calls.size}" }
        { 'name' => args['name'], 'files' => files }
      end
    end
  end

  before { saving_tool }
  after { Mcp::Tool.registry.delete(saving_tool) }

  def answer(args) = JSON.parse(Mcp::Tool.find('saving_for_spec').invoke(args).first[:text])

  it 'labels a new snapshot with its time and how to share it' do
    first = answer('name' => 'a')
    expect(first['snapshot']).to include('reused' => false, 'note' => a_string_including('use its key'))
    expect(Time.iso8601(first['snapshot']['made_at'])).to be_within(5).of(Time.now)
  end

  it 'reuses the snapshot for the same arguments, in any order, within the window' do
    first = answer('name' => 'a', 'fail_save' => false)
    again = answer('fail_save' => false, 'name' => 'a')
    expect(saves.size).to eq(1)
    expect(again['files']['key']).to eq(first['files']['key'])
    expect(again['snapshot']).to include('reused' => true, 'made_at' => first['snapshot']['made_at'])
  end

  it 'makes a new snapshot for other arguments, after the window, or after a failed save' do
    answer('name' => 'a')
    answer('name' => 'b')
    expect(saves.size).to eq(2)
    answer('name' => 'c', 'fail_save' => true)
    answer('name' => 'c', 'fail_save' => true)
    expect(saves.size).to eq(4)
    key = described_class.key_for('saving_for_spec', { 'name' => 'a' })
    described_class.fetch(key, now: Time.now + described_class::DEFAULT_WINDOW + 1) do
      { 'files' => { 'key' => 'late' } }
    end
    expect(answer('name' => 'a')['files']['key']).not_to eq('key-1')
  end

  it 'reuses for 24 hours by default, and never when a tool sets its window to 0' do
    expect(saving_tool.snapshot_window).to eq(86_400)
    saving_tool.snapshot_window 0
    answer('name' => 'a')
    answer('name' => 'a')
    expect(saves.size).to eq(2)
  end

  it 'keeps at most MAX_ENTRIES snapshots' do
    (described_class::MAX_ENTRIES + 5).times { |i| answer('name' => "n#{i}") }
    answer('name' => 'n0')
    expect(saves.size).to eq(described_class::MAX_ENTRIES + 6)
  end

  it 'reuses the snapshot through the web address too, which asks crawlers not to index it' do
    first = (get '/mcp/tools/saving_for_spec?name=a') && JSON.parse(last_response.body)
    expect(last_response.headers['X-Robots-Tag']).to eq('noindex, nofollow')
    get '/mcp/tools/saving_for_spec?name=a'
    expect(JSON.parse(last_response.body)['files']).to eq(first['files'])
    expect(saves.size).to eq(1)
  end

  it 'leaves read-only tools alone' do
    tool = Mcp::Tool.find('species_location')
    expect(tool.saves_snapshots?).to be(false)
  end
end
