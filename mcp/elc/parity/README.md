# Checking elc_map's clustering against CAPFITOGEN's

elc_map clusters as CAPFITOGEN3's ELCmapas tool does by default (method "kmeansbic"). That method calls
adegenet's `find.clusters` with these settings: BIC, goodfit, at most 8 clusters, standardised variables,
and principal components keeping 75% of the variance. Our code is our own Ruby (`../clustering.rb`,
`../kmeans.rb`), not R. These two scripts check that it chooses the same numbers of clusters, and nearly
the same clusters, as the R it imitates.

There is one difference by design. CAPFITOGEN fits k-means on every cell. We fit on a random sample of
50,000 cells, and then give every cell to its nearest centre. In Ruby, fitting on all 761,741 cells of
Spain at 30" was too slow: one fit with rumale's k-means took 203 s, and goodfit needs 10 starts for
each k from 2 to 8. On the sample, all three components take about 2 minutes.

## How to run it

1. Make the map and export the tables (Ruby 3.4, from the `mcp` folder). This takes about 4 minutes and
   uses about 0.5 GB of RAM:

       ruby elc/parity/export.rb ../../germplasm-net-map-layers/fdp/catalogs/catalog.ttl /tmp/parity

2. Run adegenet on them (R 4 with adegenet 2.1). In the `rocker/r-ver:4` image, igraph also needs the
   system library `libglpk40`:

       Rscript elc/parity/check.R sample /tmp/parity   # the 50,000 sampled cells: seconds
       Rscript elc/parity/check.R all /tmp/parity      # every cell: about 4 minutes

## Results (2026-12-25; R 4.5, adegenet 2.1.11)

The map is the Peninsula and the Balearics at 30", 761,741 cells, with CAPFITOGEN's default variables.

| Component | R's k (sample / all cells) | Our k | ARI against ours (sample / all cells) |
|---|---|---|---|
| climate (bio1, bio12, bio18) | 6 / 6 | 6 | 0.947 / 0.946 |
| terrain (elevation, slope, latitude, longitude) | 6 / 6 | 6 | 0.981 / 0.988 |
| soil (silt, sand, available water) | 6 / 6 | 6 | 0.955 / 0.948 |

The BIC curves agree to within about 1%. An adjusted Rand index (ARI) of 1 would mean identical
clusters. The differences come from k-means' random starts and from fitting on the sample.

The test `spec/elc/engine_spec.rb` holds a smaller check: four blobs, for which adegenet gives k = 3 and
a BIC curve that ours matches to within 1.0 at every k. That k is 3, not 4, because goodfit takes the
first k whose BIC is within 10% of the range above the lowest, and then one less. We copy that faithfully.

Two edge cases were found while checking:
- On a toy set of three blobs, our best fit at k = 6 was better than R's, with a 34% lower sum of
  squares. goodfit's threshold depends on the lowest BIC, so a better optimum can change the choice
  (there, 4 against R's 3). On the Spanish map the choices agree.
- A perfect fit (a sum of squares of 0) gives a BIC of minus infinity, in R too. We put a tiny floor
  under the sum of squares; see `bic_values`.

The 170 categories come from CAPFITOGEN's own default method on these inputs (6 × 6 × 6 possible
combinations, of which 170 occur). The published maps of Spain (Parra-Quijano et al. 2012) had 27 and 49
categories, with other variables and settings.
