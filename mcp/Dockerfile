# Ruby 3.4: 3.2 is end of life, and its official image is no longer rebuilt
# (a Trivy scan on 2026-12-24 found 141 high or critical findings in it, 52
# in ruby:3.4-slim). The FLAIR-GG VP image moved to 3.4 too (its 0.4.11),
# so there is one base image to scan and patch.
ARG RUBY_IMAGE=ruby:3.4-slim

# ---- Stage 1: install the gems -------------------------------------------
# The compiler (puma has a native extension) lives only in this stage.
FROM ${RUBY_IMAGE} AS gems

# Runtime gems only. An environment variable, not `bundle config`, so the
# runtime stage (and its non-root user) sees the same setting.
ENV BUNDLE_WITHOUT=test:development

RUN apt-get update && \
    apt-get install -y --no-install-recommends build-essential && \
    rm -rf /var/lib/apt/lists/*

WORKDIR /app

# Only the dependency manifests, so this layer and the install below are
# reused until the gems themselves change.
COPY Gemfile Gemfile.lock ./

RUN bundle install --jobs "$(nproc)" --retry 5 && \
    rm -rf /usr/local/bundle/cache

# ---- Stage 2: the runtime image ------------------------------------------
FROM ${RUBY_IMAGE}

ENV LANG=C.UTF-8 \
    LC_ALL=C.UTF-8 \
    APP_ENV=production \
    BUNDLE_WITHOUT=test:development

COPY --from=gems /usr/local/bundle /usr/local/bundle

# Debian security fixes published since the base image was built.
RUN apt-get update && apt-get upgrade -y --no-install-recommends && rm -rf /var/lib/apt/lists/*

RUN useradd --system --uid 10001 --home-dir /app --shell /usr/sbin/nologin mcp

# Downloaded map-layer files (map_layers/fetcher.rb). Owned by mcp, so a named volume
# mounted here starts writable and keeps the cache across restarts.
ENV MAP_LAYERS_CACHE=/var/cache/germplasm-net-layers
RUN mkdir -p "$MAP_LAYERS_CACHE" && chown mcp:mcp "$MAP_LAYERS_CACHE"

WORKDIR /app

# Application code last: a code-only release rebuilds and ships just this layer.
COPY --chown=mcp:mcp . .

USER mcp

EXPOSE 4567

CMD ["bundle", "exec", "puma", "--bind", "tcp://0.0.0.0:4567", "--environment", "production", "config.ru"]
