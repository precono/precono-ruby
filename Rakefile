# frozen_string_literal: true

require "bundler/gem_tasks"
require "rb_sys/extensiontask"

GEMSPEC = Gem::Specification.load("precono.gemspec")

RbSys::ExtensionTask.new("precono-native", GEMSPEC) do |ext|
  ext.lib_dir = "lib/precono"

  # Platform gems carry the compiled extension for the cross-built Ruby
  # versions; keep the gemspec's floor instead of capping at the newest
  # binary so a newer Ruby installs the gem and falls back to pure Ruby.
  ext.cross_compiling do |spec|
    next if spec.platform == Gem::Platform::RUBY

    spec.required_ruby_version = GEMSPEC.required_ruby_version
  end
end

begin
  require "rspec/core/rake_task"
  RSpec::Core::RakeTask.new(:spec)
  task spec: :compile
rescue LoadError
  # RSpec is not installed in the cross-compilation container.
end

task default: :spec
