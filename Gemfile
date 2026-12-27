# frozen_string_literal: true

source "https://rubygems.org"

gemspec

gem "minitest", "~> 5.0"
gem "rake"

group :development do
  # Pinned exactly so a new Standard release can't start failing lint on its own; bump deliberately
  gem "standard", "1.56.0"
  # Generates sig/ from the inline annotations in lib/ (`rake types`)
  gem "rbs-inline", require: false
  gem "steep", require: false
  gem "benchmark-ips"
  # Mutation testing (`rake mutants`), configured in .mutineer.yml
  gem "mutineer", "~> 1.14", require: false
end

# The sources and callers the cache is made for, used by test/remote_io_test.rb and benchmark/
group :test do
  gem "zip_kit", "~> 6.4"
  gem "format_parser", "~> 2.10"
end
