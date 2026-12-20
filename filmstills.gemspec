# frozen_string_literal: true

require_relative "lib/filmstills/version"

Gem::Specification.new do |spec|
  spec.name = "filmstills"
  spec.version = Filmstills::VERSION
  spec.authors = ["filmstills"]
  spec.email = ["dev@filmstills.io"]
  spec.summary = "Official Ruby client for the filmstills API: search real film stills by description, image or line of dialogue."
  spec.description = "Search reference shots from real films by description, by image or by a line of dialogue, " \
    "and get stills and short clips. No dependencies, RBS types."
  spec.homepage = "https://filmstills.io/?utm_source=rubygems"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.1"

  spec.metadata = {
    "homepage_uri" => spec.homepage,
    "source_code_uri" => "https://github.com/filmstills/filmstills-ruby",
    "changelog_uri" => "https://github.com/filmstills/filmstills-ruby/blob/main/CHANGELOG.md",
    "documentation_uri" => "https://filmstills.io/docs/api?utm_source=rubygems",
    "bug_tracker_uri" => "https://github.com/filmstills/filmstills-ruby/issues",
    "rubygems_mfa_required" => "true"
  }

  spec.files = Dir["lib/**/*.rb", "sig/**/*.rbs", "README.md", "CHANGELOG.md", "LICENSE"]
  spec.require_paths = ["lib"]
end
