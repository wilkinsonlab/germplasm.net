require 'numo/narray'
require 'rumale/decomposition/pca'
require_relative 'kmeans'

module Elc
  # Clusters the cells of one ELC component (climate, soil or terrain) as
  # CAPFITOGEN3's ELCmapas does with its default method, "kmeansbic"
  # (ELCmapas.R, which calls adegenet's find.clusters):
  #
  # 1. standardise each variable (mean 0, standard deviation 1, as R's scale);
  # 2. principal components, keeping the fewest that hold 75% of the variance;
  # 3. k-means on those for k = 2 .. max_k, 10 starts each; k = 1 is the
  #    total sum of squares;
  # 4. BIC for each k: N log(WSS / N) + k log(N);
  # 5. adegenet's "goodfit" rule: the first k whose BIC is below the lowest
  #    BIC plus a tenth of the BIC range, MINUS ONE. (find.clusters does
  #    min(which(BIC < threshold)) - 1. The minus one is in adegenet's code;
  #    we keep it so that our maps follow CAPFITOGEN's.)
  #
  # One difference, for speed (see Kmeans): the k-means fits are made on a
  # random sample of the cells (SAMPLE, or all of them when there are
  # fewer), and every cell then goes to its nearest centre. CAPFITOGEN fits
  # on all cells.
  module Clustering
    SAMPLE = 50_000
    PERCENT_VARIANCE = 75
    STARTS = 10

    # +labels+: every row's cluster, 1-based (Numo::Int64); +k+: how many
    # clusters; +bic+: BIC for k = 1 .. max_k; +components_kept+ and
    # +variance_kept+ (percent) of the PCA; +sample+: rows the fits used.
    Result = Struct.new(:labels, :k, :bic, :components_kept, :variance_kept, :sample, keyword_init: true)

    module_function

    # @param values [Numo::DFloat] one row per cell, one column per variable, no missing values
    # @param rng [Random]
    # @return [Result]
    def run(values, max_k:, rng:, sample: SAMPLE)
      scores, kept, variance = principal_components(standardise(values))
      rows = sample_rows(scores.shape[0], sample, rng)
      xs = scores[rows, true].dup
      fits = (2..max_k).to_h { |k| [k, Kmeans.best(xs, k, rng, starts: STARTS)] }
      bic = bic_values(xs, fits.values.map(&:wss))
      k = goodfit(bic)
      Result.new(labels: labels(scores, k, fits[k]), k: k, bic: bic, components_kept: kept,
                 variance_kept: variance, sample: xs.shape[0])
    end

    # (x - mean) / sd, with R's sd (n - 1). A constant column becomes 0.
    def standardise(values)
      mean = values.mean(axis: 0)
      sd = values.stddev(axis: 0)
      sd[sd.eq(0)] = 1
      (values - mean) / sd
    end

    # The principal component scores that keep PERCENT_VARIANCE of the
    # variance, strongest first.
    # @return [Array(Numo::DFloat, Integer, Float)] scores, components kept, percent of variance kept
    def principal_components(standardised)
      return [standardised, 1, 100.0] if standardised.shape[1] == 1

      pca = Rumale::Decomposition::PCA.new(n_components: standardised.shape[1], solver: 'fpt', random_seed: 1)
      scores = pca.fit_transform(standardised)
      variance = scores.var(axis: 0).to_a
      order = variance.each_index.sort_by { |i| -variance[i] }
      share = order.map { |i| variance[i] * 100.0 / variance.sum }
      cumulative = share.each_with_object([]) { |s, out| out << ((out.last || 0) + s) }
      kept = (cumulative.index { |c| c >= PERCENT_VARIANCE - 1e-9 } || (cumulative.size - 1)) + 1
      [scores[true, order.first(kept)].dup, kept, cumulative[kept - 1]]
    end

    def sample_rows(n, sample, rng)
      return (0...n).to_a if n <= sample

      (0...n).to_a.sample(sample, random: rng).sort
    end

    # BIC for k = 1 (one cluster: the total sum of squares) and each fit.
    # A perfect fit (every cell on its centre, as where a variable has a few
    # values only) has a sum of squares of 0, whose log is -Infinity (in R
    # too); a floor of a millionth of a millionth of the total keeps the
    # numbers finite, and the choice is then the first near-perfect k, less
    # one, as goodfit makes it. All cells alike (total 0): every BIC is
    # equal and k is 1.
    def bic_values(xs, wss)
      n = xs.shape[0].to_f
      total = ((xs - xs.mean(axis: 0))**2).sum
      floor = 1e-12 * (total.positive? ? total : 1)
      ([total] + wss).each_with_index.map { |w, i| (n * Math.log([w, floor].max / n)) + (Math.log(n) * (i + 1)) }
    end

    # adegenet's goodfit (see above): with BIC for k = 1, 2, ..., the first
    # k under min + 10% of the range, less one; at least 1.
    def goodfit(bic)
      threshold = bic.min + (0.1 * (bic.max - bic.min))
      [bic.index { |b| b < threshold } || 1, 1].max
    end

    # Every row's cluster, 1-based: its nearest centre of the chosen fit.
    def labels(scores, k, fit)
      return Numo::Int64.ones(scores.shape[0]) if k == 1

      Kmeans.assign_in_batches(scores, fit.centres) + 1
    end
  end
end
