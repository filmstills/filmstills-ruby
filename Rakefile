# frozen_string_literal: true

require "bundler/gem_tasks"
require "rake/testtask"
require "standard/rake"

Rake::TestTask.new(:test) do |task|
  task.libs << "lib" << "test"
  task.test_files = FileList["test/**/*_test.rb"]
end

desc "Check the RBS signatures"
task :rbs do
  sh "rbs", *%w[-r uri -r net-http -r openssl -r json -r stringio], "-I", "sig", "validate"
end

task default: %i[test standard rbs]
