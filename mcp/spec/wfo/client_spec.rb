# frozen_string_literal: false

require_relative '../spec_helper'

# The WFO GraphQL API is replaced by a stub that answers each aliased
# field from WFO_FIXTURES, keyed by the exact string the tool sent - so
# these specs also pin what the tool sends (cleaned names, lowercased IDs).
# WFO GraphQL TaxonName records, shaped as the tool requests them.
module WfoFixtures
  module_function

  def taxon(id, name, authors, role:, rank: 'species', accepted: :self)
    accepted = [id, name, authors, rank] if accepted == :self
    usage = accepted && {
      'id' => "#{accepted[0]}-2026-06",
      'hasName' => {
        'id' => accepted[0], 'stableUri' => "https://list.worldfloraonline.org/#{accepted[0]}",
        'fullNameStringPlain' => "#{accepted[1]} #{accepted[2]}", 'fullNameStringNoAuthorsPlain' => accepted[1],
        'rank' => accepted[3], 'role' => 'accepted'
      }
    }
    {
      'id' => id, 'stableUri' => "https://list.worldfloraonline.org/#{id}",
      'fullNameStringPlain' => "#{name} #{authors}", 'fullNameStringNoAuthorsPlain' => name,
      'rank' => rank, 'role' => role, 'currentPreferredUsage' => usage
    }
  end

  def found(match, candidates = [])
    { 'match' => match, 'candidates' => candidates, 'error' => false, 'errorMessage' => nil }
  end

  QUERCUS_ILEX = taxon('wfo-0000291202', 'Quercus ilex', 'L.', role: 'accepted')
  HELFERIANA = ['wfo-0000291077', 'Quercus helferiana', 'A.DC.', 'species'].freeze
  QUERCUS_ILEX_LOUR = taxon('wfo-0000291203', 'Quercus ilex', 'Lour.', role: 'synonym', accepted: HELFERIANA)
  AUREUS = ['wfo-0000214073', 'Adenocarpus complicatus subsp. aureus', '(Cav.) Vicioso', 'subspecies'].freeze
  GIBBSIANUS = taxon('wfo-0001033776', 'Adenocarpus gibbsianus', 'Castrov. & Talavera', role: 'synonym',
                                                                                        accepted: AUREUS)
  TOMATO = ['wfo-0001029216', 'Solanum lycopersicum', 'L.', 'species'].freeze
  CERASIFORME = ['(Dunal) Spooner', '(Dunal) Fosberg'].each_with_index.map do |authors, i|
    taxon("wfo-000102921#{8 + i}", 'Solanum lycopersicum var. cerasiforme', authors,
          role: 'synonym', rank: 'variety', accepted: TOMATO)
  end
  ALCHEMILLAS = (1..8).map { |i| taxon("wfo-000101860#{i}", "Alchemilla look#{i}", 'Juz.', role: 'accepted') }

  WFO_FIXTURES = {
    'Quercus ilex L.' => found(QUERCUS_ILEX),
    'Adenocarpus gibbsianus' => found(GIBBSIANUS),
    'Narcisus bujei' => found(taxon('wfo-0000696632', 'Narcissus bujei', '(Fern.Casas) Fern.Casas', role: 'accepted')),
    # Homonyms of different taxa; the deprecated one must never be offered.
    'Quercus ilex' => found(nil, [QUERCUS_ILEX_LOUR, QUERCUS_ILEX,
                                  taxon('wfo-0000999999', 'Quercus ilex', 'Bad.', role: 'deprecated', accepted: nil)]),
    # One name under two authors, both synonyms of the same accepted taxon.
    'Solanum lycopersicum var. cerasiforme' => found(nil, CERASIFORME),
    'Alchemilla fontquerii' => found(nil, ALCHEMILLAS),
    'Quercus ilex balota' => found(nil, [QUERCUS_ILEX]),
    'Lavandula' => found(taxon('wfo-4000020772', 'Lavandula', 'L.', role: 'accepted', rank: 'genus')),
    'Mentha × piperita' => found(taxon('wfo-0000241184', 'Mentha × piperita', 'L.', role: 'accepted')),
    'Xyzzy plugh' => found(nil, []),
    'wfo-0001033776' => GIBBSIANUS,
    'wfo-9999999999' => nil
  }.freeze
end

RSpec.describe Wfo::Client do
  include WfoFixtures

  # Requests WFO received, as the variables hash of each.
  let(:sent) { [] }

  def stub_wfo(&html_when)
    stub_request(:post, described_class::ENDPOINT).to_return do |request|
      variables = JSON.parse(request.body)['variables']
      sent << variables
      if html_when&.call(variables)
        { status: 200, body: '<!DOCTYPE HTML><html>Fatal error</html>' }
      else
        data = variables.to_h { |key, value| ["n#{key.delete_prefix('v')}", WfoFixtures::WFO_FIXTURES.fetch(value)] }
        { status: 200, body: { data: data }.to_json, headers: { 'Content-Type' => 'application/json' } }
      end
    end
  end

  def match(*names)
    JSON.parse(JSON.generate(described_class.match(names)))
  end

  def result_for(*names)
    match(*names)['results'].first
  end

  before { stub_wfo }

  it 'maps an exact match with high confidence, naming the WFO release' do
    out = match('Quercus ilex L.')
    expect(out['classification']).to eq('2026-06')
    result = out['results'].first
    expect(result).to include('input' => 'Quercus ilex L.', 'confidence' => 'high', 'low_confidence_alternatives' => [])
    expect(result['best_guess']).to include('wfo_id' => 'wfo-0000291202', 'name' => 'Quercus ilex',
                                            'name_with_authors' => 'Quercus ilex L.', 'role' => 'accepted',
                                            'uri' => 'https://list.worldfloraonline.org/wfo-0000291202')
    expect(result['best_guess']['accepted']).to include('wfo_id' => 'wfo-0000291202', 'name' => 'Quercus ilex')
  end

  it 'gives the accepted name for a synonym' do
    result = result_for('Adenocarpus gibbsianus')
    expect(result['confidence']).to eq('high')
    expect(result['best_guess']['role']).to eq('synonym')
    expect(result['best_guess']['accepted']).to include('wfo_id' => 'wfo-0000214073',
                                                        'name' => 'Adenocarpus complicatus subsp. aureus')
  end

  it 'lowers confidence to medium when WFO corrected the spelling' do
    result = result_for('Narcisus bujei')
    expect(result['confidence']).to eq('medium')
    expect(result['note']).to include('corrected the spelling to Narcissus bujei')
  end

  it 'picks the accepted homonym as a medium-confidence guess, offers the other, and drops deprecated names' do
    result = result_for('Quercus ilex')
    expect(result['confidence']).to eq('medium')
    expect(result['best_guess']['name_with_authors']).to eq('Quercus ilex L.')
    expect(result['low_confidence_alternatives'].map { |a| a['name_with_authors'] }).to eq(['Quercus ilex Lour.'])
    expect(result['low_confidence_alternatives'].first['accepted']['name']).to eq('Quercus helferiana')
  end

  it 'is confident when every same-spelled name leads to one accepted taxon' do
    result = result_for('Solanum lycopersicum var. cerasiforme')
    expect(result['confidence']).to eq('high')
    expect(result['best_guess']['accepted']['name']).to eq('Solanum lycopersicum')
    expect(result['low_confidence_alternatives'].size).to eq(1)
  end

  it 'falls back to the closest-looking candidate with low confidence and at most five alternatives' do
    result = result_for('Alchemilla fontquerii')
    expect(result['confidence']).to eq('low')
    expect(result['best_guess']['name']).to eq('Alchemilla look1')
    expect(result['low_confidence_alternatives'].size).to eq(5)
  end

  it 'does not treat a further epithet as authors' do
    expect(result_for('Quercus ilex balota')['confidence']).to eq('low')
  end

  it 'reports no match plainly' do
    result = result_for('Xyzzy plugh')
    expect(result).to include('confidence' => 'none', 'best_guess' => nil, 'low_confidence_alternatives' => [])
  end

  it 'looks up WFO IDs and URIs directly' do
    results = match('WFO-0001033776', 'https://www.worldfloraonline.org/taxon/wfo-9999999999')['results']
    expect(sent.first.values).to eq(%w[wfo-0001033776 wfo-9999999999])
    expect(results[0]['best_guess']['accepted']['name']).to eq('Adenocarpus complicatus subsp. aureus')
    expect(results[1]).to include('confidence' => 'none', 'note' => 'No WFO name has this ID.')
  end

  it 'rewrites sp. and hybrid signs before sending, and never sends a blank name' do
    results = match('Lavandula sp.', 'Mentha x piperita', '  ')['results']
    expect(sent.first.values).to eq(['Lavandula', 'Mentha × piperita'])
    expect(results[0]['note']).to include('genus-level')
    expect(results[0]['best_guess']['rank']).to eq('genus')
    expect(results[1]['best_guess']['name']).to eq('Mentha × piperita')
    expect(results[2]).to include('input' => '', 'confidence' => 'none', 'note' => 'Empty input.')
  end

  it 'sends a long list in batches of 50 and keeps input order' do
    names = ['Quercus ilex L.', 'Adenocarpus gibbsianus'] * 60
    results = match(*names)['results']
    expect(sent.map(&:size)).to eq([50, 50, 20])
    expect(results.map { |r| r['input'] }).to eq(names)
  end

  it 'asks again in halves when WFO fails a whole batch, so one bad name costs only its own result' do
    stub_wfo { |variables| variables.values.include?('Xyzzy plugh') }
    results = match('Quercus ilex L.', 'Xyzzy plugh', 'Adenocarpus gibbsianus')['results']
    expect(results.map { |r| r['confidence'] }).to eq(%w[high none high])
    expect(results[1]['note']).to include("WFO's server failed on this name")
  end

  it 'finds one bad name in a full batch with about a dozen extra requests, not 50' do
    names = (['Quercus ilex L.'] * 30) + ['Xyzzy plugh'] + (['Adenocarpus gibbsianus'] * 19)
    stub_wfo { |variables| variables.values.include?('Xyzzy plugh') }
    results = match(*names)['results']
    expect(sent.size).to be <= 13
    expect(results.count { |r| r['confidence'] == 'high' }).to eq(49)
    expect(results[30]['note']).to include("WFO's server failed on this name")
  end

  it 'caps the extra requests per call, and marks the names it did not ask about again' do
    stub_wfo { |variables| variables.size > 1 }
    results = match(*(['Quercus ilex L.'] * 200))['results']
    expect(sent.size).to eq(4 + described_class::RETRY_REQUESTS)
    unchecked = results.select { |r| r['note'].start_with?('Not checked') }
    expect(unchecked).not_to be_empty
    expect(results.size).to eq(200)
  end

  it 'names the project in its User-Agent, so WFO can see who is calling' do
    match('Quercus ilex L.')
    expect(WebMock).to have_requested(:post, described_class::ENDPOINT)
      .with(headers: {
              'User-Agent' => %r{\Agermplasm-net-mcp/\S+ \(\+https://github\.com/wilkinsonlab/germplasm\.net\)\z}
            })
  end

  # Seen live on 2026-12-21: Cloudflare's "Just a moment..." challenge, HTTP
  # 403, for every request. Not a bad name, so no per-name retry: WFO is down.
  it 'reports WFO as down, not every name as unmatched, when WFO refuses the request' do
    stub_request(:post, described_class::ENDPOINT)
      .to_return(status: 403, body: '<!DOCTYPE html><title>Just a moment...</title>')
    expect { match('Quercus ilex L.', 'Adenocarpus gibbsianus') }
      .to raise_error(Http::Error, /answered HTTP 403/)
    expect(WebMock).to have_requested(:post, described_class::ENDPOINT).once
  end

  it 'refuses an empty or over-long list' do
    expect { described_class.match([]) }.to raise_error(ArgumentError, /names is required/)
    expect { described_class.match(['Quercus ilex L.'] * 201) }.to raise_error(ArgumentError, /at most 200/)
  end

  it 'is callable through the MCP endpoint, and a WFO outage becomes a tool error the model can read' do
    rpc = lambda do
      post '/mcp',
           { jsonrpc: '2.0', id: 1, method: 'tools/call',
             params: { name: 'wfo_name_match', arguments: { names: ['Quercus ilex L.'] } } }.to_json,
           { 'CONTENT_TYPE' => 'application/json' }
      JSON.parse(last_response.body)['result']
    end
    result = rpc.call
    expect(result['isError']).to be(false)
    expect(JSON.parse(result['content'].first['text'])['results'].first['confidence']).to eq('high')

    stub_request(:post, described_class::ENDPOINT).to_timeout
    result = rpc.call
    expect(result['isError']).to be(true)
    expect(result['content'].first['text']).to include('World Flora Online is not answering properly')
  end

  it 'turns an empty list into a tool error, not a crash' do
    result = Mcp::Server.handle({ 'jsonrpc' => '2.0', 'id' => 1, 'method' => 'tools/call',
                                  'params' => { 'name' => 'wfo_name_match', 'arguments' => { 'names' => [] } } })
    expect(result[:result][:isError]).to be(true)
    expect(result[:result][:content].first[:text]).to include('Missing required argument(s): names')
  end
end
