require_relative '../spec_helper'

# The parts of an ELC map, each on data small enough to check by hand. The
# whole tool, with stand-in publishers, is in elc_map_spec.rb.
RSpec.describe 'ELC engine' do
  describe Elc::Grid do
    it "lines up with CHELSA's 30-arc-second grid and covers the box" do
      grid = described_class.covering([-9.3, 36.0, 3.3, 43.8], arcsec: 30)
      cell = 30 / 3600.0
      expect(((grid.x0 - described_class::ORIGIN[0]) / cell).round(6) % 1).to eq(0)
      expect(((described_class::ORIGIN[1] - grid.y0) / cell).round(6) % 1).to eq(0)
      box = grid.bbox
      expect(box[0]).to be <= -9.3
      expect(box[1]).to be <= 36.0
      expect(box[2]).to be >= 3.3
      expect(box[3]).to be >= 43.8
      expect(grid.lon(0)).to be_within(1e-9).of(grid.x0 + (cell / 2))
      expect(grid.lat(0)).to be_within(1e-9).of(grid.y0 - (cell / 2))
    end

    it 'takes only the resolutions CAPFITOGEN offers' do
      expect { described_class.covering([0, 40, 1, 41], arcsec: 45) }.to raise_error(ArgumentError, /30, 150, 300, 600/)
    end
  end

  describe Elc::Area do
    # A 1 x 1 degree square with a 0.6 x 0.6 hole, and an island to its east.
    def feature(*rings)
      rings = rings.map(&:flatten)
      xs = rings.flat_map { |r| r.each_slice(2).map(&:first) }
      ys = rings.flat_map { |r| r.each_slice(2).map(&:last) }
      MapLayers::Feature.new({}, rings, [xs.min, ys.min, xs.max, ys.max])
    end

    let(:grid) { Elc::Grid.new(0.0, 41.0, 600, 18, 6) } # cells of 1/6 degree: lon 0-3, lat 40-41
    let(:square) do
      feature([[0, 40], [1, 40], [1, 41], [0, 41], [0, 40]], [[0.2, 40.2], [0.8, 40.2], [0.8, 40.8],
                                                              [0.2, 40.8], [0.2, 40.2]])
    end
    let(:island) { feature([[2, 40.5], [2.5, 40.5], [2.5, 41], [2, 41], [2, 40.5]]) }

    def cell_at(lon, lat)
      (((41.0 - lat) / grid.cell).floor * grid.width) + ((lon - 0.0) / grid.cell).floor
    end

    it 'fills the cells whose centres lie inside, leaving holes empty and islands in' do
      mask = described_class.mask([square, island], grid)
      expect(mask[cell_at(0.1, 40.9)]).to eq(1)
      expect(mask[cell_at(0.5, 40.5)]).to eq(0) # the hole
      expect(mask[cell_at(1.5, 40.5)]).to eq(0) # between
      expect(mask[cell_at(2.25, 40.75)]).to eq(1) # the island
      expect(mask[cell_at(2.25, 40.25)]).to eq(0) # south of it
      # The square has 6 x 6 cell centres, the hole 4 x 4, the island 3 x 3.
      expect(mask.sum).to eq(36 - 16 + 9)
    end

    it 'agrees with Geometry.contains? on every cell centre' do
      mask = described_class.mask([square, island], grid)
      expected = (0...grid.size).map do |i|
        lon = grid.lon(i % grid.width)
        lat = grid.lat(i / grid.width)
        [square, island].any? { |f| MapLayers::Geometry.contains?(f, lon, lat) } ? 1 : 0
      end
      expect(mask.to_a).to eq(expected)
    end
  end

  describe Elc::Clustering do
    # Four blobs at the corners of a square. adegenet's find.clusters, with
    # CAPFITOGEN's settings, gives k = 3 (goodfit's "less one") and these BIC
    # (R 4.5, adegenet 2.1.11; ours run 1.0 lower at every k, which leaves
    # the choice unchanged).
    it 'chooses as adegenet does on the same data, with the same BIC curve' do
      rng = Random.new(3)
      corners = [[0, 0], [10, 0], [0, 10], [10, 10]]
      rows = Array.new(800) { |i| corners[i % 4].map { |c| c + (0.5 * (rng.rand - 0.5)) } }
      result = described_class.run(Numo::DFloat.cast(rows), max_k: 6, rng: Random.new(1))
      r_bic = [561.2, 14.0, -534.2, -5117.2, -5202.1, -5286.3]
      expect(result.k).to eq(3)
      expect(result.components_kept).to eq(2)
      result.bic.zip(r_bic).each { |ours, r| expect(ours).to be_within(1.5).of(r) }
      expect(result.labels.to_a.uniq.sort).to eq([1, 2, 3])
      # Two corners share a cluster; no corner is split.
      expect(result.labels.to_a.each_slice(4).map(&:itself).uniq.size).to eq(1)
    end

    it "replicates goodfit's 'less one' (first k under min + 10% of the range, less one)" do
      # BIC for k = 1..5: the first under 100 + 0.1 * 900 = 190 is k = 3 (index 2), so 2.
      expect(described_class.goodfit([1000, 500, 150, 100, 120])).to eq(2)
      expect(described_class.goodfit([1000, 100, 120])).to eq(1)
    end

    it 'keeps the principal components that explain 75% of the variance' do
      rng = Random.new(5)
      rows = Array.new(500) do
        a = rng.rand
        [a, a + (0.01 * rng.rand), rng.rand * 0.01]
      end
      scores, kept, variance = described_class.principal_components(described_class.standardise(Numo::DFloat.cast(rows)))
      expect(kept).to be < 3
      expect(variance).to be >= 75
      expect(scores.shape).to eq([500, kept])
    end
  end

  describe Elc::Kmeans do
    it 'never returns a worse fit than one of its starts' do
      x = Numo::DFloat.new(200, 2).rand(Random.new(1).rand(1000))
      best = described_class.best(x, 4, Random.new(2), starts: 5)
      single = described_class.fit(x, 4, Random.new(2), 0)
      expect(best.wss).to be <= single.wss + 1e-9
    end
  end

  describe Elc::Terrain do
    it "gives a plane's slope (Horn's method) at every cell, and level ground at the edges' missing neighbours" do
      grid = Elc::Grid.new(0.0, 0.5, 30, 5, 5) # on the equator, 30" cells (~926 m)
      metres = grid.cell * Elc::Terrain::METRES_PER_DEGREE
      rise = 0.1 * metres # 10% eastwards
      elevation = Numo::SFloat.cast((0...25).map { |i| (i % 5) * rise })
      slope = described_class.slope(elevation, grid, Numo::Int64.cast([12]))
      expect(slope[0]).to be_within(0.01).of(Math.atan(0.1) * 180 / Math::PI)
      flat = described_class.slope(Numo::SFloat.new(25).fill(100), grid, Numo::Int64.cast([0, 12, 24]))
      expect(flat.to_a).to all(be_within(1e-9).of(0))
    end
  end

  describe Elc::Categories do
    it "numbers the combinations that occur, in CAPFITOGEN's order (climate, terrain, soil), 0 where any is missing" do
      clusters = { 'climate' => Numo::Int64[1, 1, 2, 2, 0], 'terrain' => Numo::Int64[1, 1, 1, 3, 1],
                   'soil' => Numo::Int64[2, 2, 1, 1, 1] }
      category, table = described_class.number(clusters)
      expect(category.to_a).to eq([1, 1, 2, 3, 0])
      expect(table.map { |r| r.values_at('code', 'climate', 'terrain', 'soil', 'cells') })
        .to eq([['112', 1, 1, 2, 2], ['211', 2, 1, 1, 1], ['231', 2, 3, 1, 1]])
    end

    it 'describes each category, ignoring cells without a value' do
      described = described_class.describe(Numo::Int64[1, 1, 2], { 't' => Numo::DFloat[10, Float::NAN, 4] })
      expect(described).to eq(1 => { 't' => { 'mean' => 10.0, 'min' => 10.0, 'max' => 10.0 } },
                              2 => { 't' => { 'mean' => 4.0, 'min' => 4.0, 'max' => 4.0 } })
    end
  end

  describe Elc::Variables do
    let(:rain) do
      MapLayers::Layer.new(iri: 'https://example.test/rain', title: 'Rain', unit_kind: 'mm', cell_value: :measurement,
                           distributions: [], parts: [])
    end
    let(:provinces) do
      MapLayers::Layer.new(iri: 'https://example.test/provinces', title: 'Provinces', distributions: [], parts: [])
    end
    let(:find) { ->(iri) { { rain.iri => rain, provinces.iri => provinces }[iri] } }

    it "uses CAPFITOGEN's defaults when none are given" do
      expect(described_class.chosen('climate', nil, find: find).map(&:name))
        .to eq(%w[annual_mean_temperature annual_precipitation warmest_quarter_precipitation])
      expect(described_class.chosen('terrain', [],
                                    find: find).map(&:name)).to eq(%w[elevation slope latitude longitude])
      expect(described_class.chosen('soil', [''], find: find).map(&:name)).to eq(%w[silt sand available_water])
    end

    it 'takes built-in names in any component, and measurement layers by IRI' do
      chosen = described_class.chosen('soil', ['elevation', rain.iri], find: find)
      expect(chosen.map { |v| [v.name, v.component] }).to eq([%w[elevation soil], [rain.iri, 'soil']])
      expect(described_class.defaults('terrain').first.component).to eq('terrain') # the built-in is left alone
    end

    it 'refuses unknown names and layers of units, saying what would work' do
      expect { described_class.chosen('climate', ['rainfall'], find: find) }
        .to raise_error(ArgumentError, /neither a variable name \(annual_mean_temperature/)
      expect { described_class.chosen('climate', [provinces.iri], find: find) }
        .to raise_error(ArgumentError, /Provinces gives units, not a value per point/)
    end
  end

  describe Elc::Jobs do
    before { described_class.clear }
    after { described_class.clear }

    it 'answers within the wait when the job is quick, then forgets it' do
      expect(described_class.run('a', wait: 5) { 42 }).to eq([:done, 42])
      expect(described_class.run('a', wait: 5) { 43 }).to eq([:done, 43])
    end

    it 'says running, hands the answer to the next call, and makes one map at a time' do
      gate = Queue.new
      state, started = described_class.run('slow', wait: 0.05) { gate.pop }
      expect(state).to eq(:running)
      expect(described_class.run('other', wait: 0.05) { 1 }).to eq([:busy, started])
      expect(described_class.run('slow', wait: 0.05) { raise 'not run twice' }.first).to eq(:running)
      gate << :map
      expect(described_class.run('slow', wait: 5) { raise 'not run twice' }).to eq(%i[done map])
    end

    it 'passes a failure on once; the next call starts afresh' do
      expect { described_class.run('bad', wait: 5) { raise ArgumentError, 'no such unit' } }
        .to raise_error(ArgumentError, 'no such unit')
      expect(described_class.run('bad', wait: 5) { :fine }).to eq(%i[done fine])
    end
  end
end
