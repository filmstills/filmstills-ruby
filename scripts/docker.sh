#!/bin/sh
# Runs a command in Ruby in Docker, for a machine without Ruby: scripts/docker.sh bundle exec rake
# RUBY_VERSION picks the image, 4.0 by default.
exec docker run --rm -i -u "$(id -u):$(id -g)" -e HOME=/tmp -e BUNDLE_PATH=/app/vendor/bundle \
  -e FILMSTILLS_API_KEY -v "$PWD:/app" -w /app "ruby:${RUBY_VERSION:-4.0}" "$@"
