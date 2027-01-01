# frozen_string_literal: true

require "bundler/gem_tasks"
require "rspec/core/rake_task"
require "rb_sys/extensiontask"

GEMSPEC = Gem::Specification.load("precono.gemspec")

RbSys::ExtensionTask.new("precono-native", GEMSPEC) do |ext|
  ext.lib_dir = "lib/precono"
end

RSpec::Core::RakeTask.new(:spec)

task spec: :compile

task default: :spec
