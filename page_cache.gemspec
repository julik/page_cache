# frozen_string_literal: true

require_relative "lib/page_cache/version"

Gem::Specification.new do |spec|
  spec.name = "page_cache"
  spec.version = PageCache::VERSION
  spec.authors = ["Julik Tarkhanov"]
  spec.email = ["me@julik.nl"]
  spec.summary = "Reads any IO in whole pages and keeps them, in memory or in a tempfile"
  spec.description = "Wraps a readable IO (a remote one, for instance) so that many small reads close " \
    "together cost one read of the source. Pages are kept in memory or in an anonymous tempfile, " \
    "optionally bounded with LRU eviction."
  spec.homepage = "https://github.com/julik/page_cache"
  spec.license = "MIT"
  spec.metadata = {
    "source_code_uri" => "https://github.com/julik/page_cache",
    "changelog_uri" => "https://github.com/julik/page_cache/blob/main/CHANGELOG.md",
    "bug_tracker_uri" => "https://github.com/julik/page_cache/issues",
    "rubygems_mfa_required" => "true"
  }
  spec.required_ruby_version = ">= 3.4"
  spec.files = Dir["lib/**/*.rb", "sig/**/*.rbs", "README.md", "CHANGELOG.md", "LICENSE"]
  spec.require_paths = ["lib"]
  spec.add_dependency "measurometer", "~> 1.3"
end
