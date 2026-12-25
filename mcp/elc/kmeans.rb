require 'numo/narray'

module Elc
  # k-means (Lloyd's algorithm with k-means++ starts) on numo arrays.
  #
  # Written here rather than taken from rumale-clustering: on ~700,000 cells
  # rumale's KMeans ran 203 s for one 8-cluster fit, because it stops only
  # when the centres' mean movement falls below a fixed 1e-4. This stops as
  # scikit-learn does, when the centres' total squared movement falls below
  # 1e-4 times the data's mean variance, which takes tens of iterations.
  module Kmeans
    # +labels+: each row's cluster, 0-based (Numo::Int64); +centres+: k rows;
    # +wss+: the within-cluster sum of squares; +iterations+ of the best start.
    Fit = Struct.new(:labels, :centres, :wss, :iterations)

    MAX_ITERATIONS = 300
    TOLERANCE = 1e-4

    module_function

    # The best (lowest wss) of +starts+ fits.
    # @param x [Numo::DFloat] rows to cluster (n x d)
    # @param rng [Random]
    def best(x, k, rng, starts: 10)
      tol = TOLERANCE * x.var(axis: 0).mean
      Array.new(starts) { fit(x, k, rng, tol) }.min_by(&:wss)
    end

    def fit(x, k, rng, tol)
      centres = plus_plus(x, k, rng)
      squares = (x**2).sum(axis: 1).expand_dims(1)
      columns = (0...x.shape[1]).map { |j| x[true, j].dup }
      iterations = 0
      MAX_ITERATIONS.times do
        iterations += 1
        old = centres
        centres = means(assign(x, centres, squares)[0], columns, old)
        break if ((centres - old)**2).sum <= tol
      end
      labels, distances = assign(x, centres, squares)
      Fit.new(labels, centres, distances.sum, iterations)
    end

    # Each cluster's mean, one weighted count per variable (numo's bincount,
    # in C); a cluster left empty keeps its old centre.
    def means(labels, columns, old)
      k = old.shape[0]
      counts = Numo::DFloat.cast(labels.bincount(minlength: k))
      centres = Numo::DFloat.zeros(*old.shape)
      columns.each_with_index do |column, j|
        centres[true, j] = labels.bincount(column, minlength: k) / Numo::DFloat.maximum(counts, 1)
      end
      empty = counts.eq(0).where
      centres[empty, true] = old[empty, true] if empty.size.positive?
      centres
    end

    # k-means++ (Arthur and Vassilvitskii 2007): each next centre is a row
    # drawn with probability proportional to its squared distance from the
    # nearest centre already chosen.
    def plus_plus(x, k, rng)
      n = x.shape[0]
      centres = Numo::DFloat.zeros(k, x.shape[1])
      centres[0, true] = x[rng.rand(n), true]
      nearest = ((x - centres[0, true])**2).sum(axis: 1)
      (1...k).each do |j|
        cumulative = nearest.cumsum
        pick = cumulative.ge(rng.rand * cumulative[-1]).where[0] || (n - 1)
        centres[j, true] = x[pick, true]
        nearest = Numo::DFloat.minimum(nearest, ((x - centres[j, true])**2).sum(axis: 1))
      end
      centres
    end

    # Each row's nearest centre (0-based) and its squared distance to it.
    # @return [Array(Numo::Int64, Numo::DFloat)]
    def assign(x, centres, squares = (x**2).sum(axis: 1).expand_dims(1))
      distances = squares - (2 * x.dot(centres.transpose)) + (centres**2).sum(axis: 1).expand_dims(0)
      k = centres.shape[0]
      labels = distances.min_index(axis: 1) - (Numo::Int64.new(x.shape[0]).seq * k)
      [labels, Numo::DFloat.maximum(distances.min(axis: 1), 0)]
    end

    # Rows in batches, to keep the n x k distance matrix small for millions
    # of rows: the same result as assign, less memory.
    def assign_in_batches(x, centres, batch: 200_000)
      n = x.shape[0]
      labels = Numo::Int64.zeros(n)
      (0...n).step(batch) do |from|
        upto = [from + batch, n].min
        labels[from...upto] = assign(x[from...upto, true], centres)[0]
      end
      labels
    end
  end
end
