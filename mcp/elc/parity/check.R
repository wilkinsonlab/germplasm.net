# CAPFITOGEN3's clustering (ELCmapas.R, method "kmeansbic": adegenet's find.clusters) on the tables
# export.rb writes, compared with our clusters by the adjusted Rand index. See README.md.
#   Rscript check.R sample   # only the cells our k-means was fitted on (seconds)
#   Rscript check.R all      # every cell (minutes)
suppressMessages(library(adegenet))
args <- commandArgs(trailingOnly = TRUE)
mode <- if (length(args) > 0) args[1] else "sample"
folder <- if (length(args) > 1) args[2] else "/parity"

ari <- function(a, b) {  # adjusted Rand index (Hubert and Arabie 1985)
  t <- table(a, b); c2 <- function(x) sum(choose(x, 2))
  s <- c2(t); ea <- c2(rowSums(t)) * c2(colSums(t)) / choose(sum(t), 2); m <- (c2(rowSums(t)) + c2(colSums(t))) / 2
  (s - ea) / (m - ea)
}

set.seed(1)
for (component in c("climate", "terrain", "soil")) {
  d <- read.csv(file.path(folder, paste0(component, ".csv")))
  vars <- setdiff(names(d), c("ours", "in_sample"))
  rows <- if (mode == "sample") d$in_sample == 1 else rep(TRUE, nrow(d))
  # As ELCmapas: scale() over all cells, then find.clusters with its settings.
  x <- data.frame(scale(d[, vars, drop = FALSE]))[rows, , drop = FALSE]
  t0 <- proc.time()[["elapsed"]]
  fit <- find.clusters(x, stat = "BIC", choose.n.clust = FALSE, criterion = "goodfit", max.n.clust = 8,
                       center = TRUE, scale = TRUE, pca.select = "percVar", perc.pca = 75)
  secs <- proc.time()[["elapsed"]] - t0
  r <- as.numeric(fit$grp); ours <- d$ours[rows]
  cat(sprintf("%s (%s, %d cells): R k=%d, ours k=%d; ARI(R, ours)=%.3f; %.0f s\n", component, mode, sum(rows),
              length(unique(r)), length(unique(ours)), ari(r, ours), secs))
  cat("  R BIC:", paste(round(fit$Kstat, 1), collapse = " "), "\n")
}
