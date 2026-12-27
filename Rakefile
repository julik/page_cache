# frozen_string_literal: true

require "bundler/gem_tasks"
require "rake/testtask"
require "standard/rake"

Rake::TestTask.new(:test) do |t|
  t.libs << "test" << "lib"
  t.test_files = FileList["test/**/*_test.rb"]
  t.warning = true
end

desc "Regenerate sig/ from the inline RBS annotations in lib/, validate it and type-check lib/ with Steep"
task :types do
  rm_rf "sig"
  sh "bundle exec rbs-inline --output=sig lib"
  sh "bundle exec rbs -I sig -I sig-external validate"
  sh "bundle exec steep check"
end

desc "Mutate lib/ and run the tests against each mutant; fails on any survivor not ignored in .mutineer.yml"
task :mutants do
  sh "bundle exec mutineer run lib"
end

task default: [:test, :"standard:fix", :types]
