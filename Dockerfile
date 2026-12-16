# syntax=docker/dockerfile:1
# check=error=true

# Production Docker image for Colorist Space.
# Make sure RUBY_VERSION matches .ruby-version.

ARG RUBY_VERSION=3.3.14
FROM docker.io/library/ruby:${RUBY_VERSION}-slim AS base

WORKDIR /rails

# Runtime dependencies.
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      ca-certificates \
      curl \
      libjemalloc2 \
      libvips \
      libmariadb3 && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# Production environment.
ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development:test"

# Build stage.
FROM base AS build

# Dependencies required to build native gems.
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y \
      build-essential \
      default-libmysqlclient-dev \
      git \
      pkg-config && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

# Install application gems.
COPY Gemfile Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ \
      "${BUNDLE_PATH}"/ruby/*/cache \
      "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git && \
    bundle exec bootsnap precompile --gemfile

# Copy application code.
COPY . .

# Precompile application code.
RUN bundle exec bootsnap precompile app/ lib/

# Precompile assets without production secrets.
RUN SECRET_KEY_BASE_DUMMY=1 ./bin/rails assets:precompile

# Final production image.
FROM base

# Copy built artifacts.
COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build /rails /rails

# Run application as a non-root user.
RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 \
      --create-home --shell /bin/bash && \
    chown -R rails:rails db log storage tmp

USER 1000:1000

# Prepare databases and start the application.
ENTRYPOINT ["/rails/bin/docker-entrypoint"]

# Start Rails through Thruster.
EXPOSE 80
CMD ["./bin/thrust", "./bin/rails", "server"]
