# syntax=docker/dockerfile:1
# Generic Rails 7.1+/8 image with PostgreSQL. If `rails new` already generated a
# Dockerfile for your app, prefer that one: it is tuned to your Gemfile.

ARG RUBY_VERSION=3.4

# ---------- Base: runtime packages only ----------
FROM ruby:${RUBY_VERSION}-slim AS base

WORKDIR /rails

RUN apt-get update -qq \
    && apt-get install -y --no-install-recommends curl libjemalloc2 libpq5 libyaml-0-2 \
    && rm -rf /var/lib/apt/lists/*

ENV RAILS_ENV=production \
    BUNDLE_DEPLOYMENT=1 \
    BUNDLE_PATH=/usr/local/bundle \
    BUNDLE_WITHOUT=development:test

# ---------- Build: compilers, gems, assets ----------
FROM base AS build

RUN apt-get update -qq \
    && apt-get install -y --no-install-recommends build-essential git libpq-dev libyaml-dev pkg-config \
    && rm -rf /var/lib/apt/lists/*

COPY Gemfile Gemfile.lock ./
RUN bundle install \
    && rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git

COPY . .

# Precompile assets without the real master key
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile

# ---------- Final image ----------
FROM base

RUN groupadd --system --gid 1000 rails \
    && useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash

COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build --chown=rails:rails /rails /rails

USER rails

EXPOSE 3000

# Shell form is intentional: "|| exit 1" maps any failure to the unhealthy exit code
# hadolint ignore=DL3025
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
  CMD curl -fsS http://localhost:3000/up || exit 1

CMD ["./bin/rails", "server", "-b", "0.0.0.0", "-p", "3000"]
