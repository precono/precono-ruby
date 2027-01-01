# frozen_string_literal: true

require_relative "lib/precono/version"

Gem::Specification.new do |spec|
  spec.name = "precono"
  spec.version = Precono::VERSION
  spec.platform = Gem::Platform::RUBY

  spec.authors = ["Ribose Inc."]
  spec.email = ["open.source@ribose.com"]

  spec.summary = "Diagnostics and logging-channel message contract for multi-library toolchains."
  spec.description = "Precono is the shared core data model for harmonized diagnostics and " \
                     "logging channels: frozen, Ractor-safe Diagnostic, Location, Channel, LogEvent " \
                     "and Diagnostics value objects with schema-driven validation, shared enums and " \
                     "dictionary, and per-library profiles. Stdlib only, no runtime dependencies."
  spec.homepage = "https://github.com/precono/precono-ruby"
  spec.license = "MIT"

  spec.metadata = {
    "bug_tracker_uri" => "https://github.com/precono/precono-ruby/issues",
    "changelog_uri" => "https://github.com/precono/precono-ruby/blob/main/HISTORY.md",
    "documentation_uri" => "https://precono.org/",
    "homepage_uri" => "https://github.com/precono/precono-ruby",
    "source_code_uri" => "https://github.com/precono/precono-ruby",
    "rubygems_mfa_required" => "true"
  }

  spec.files = Dir.glob("{bin,ext,lib,sig,precono-schema/schema}/**/*").select { |path| File.file?(path) }.reject do |path|
    path.start_with?("ext/precono_native/target/") ||
      path.match?(/\.(?:bundle|so|dll|dylib)\z/)
  end + %w[
    Cargo.lock
    Cargo.toml
    HISTORY.md
    LICENSE
    README.adoc
    precono-schema/manifest.json
    precono.gemspec
  ]
  spec.bindir = "bin"
  spec.executables = ["precono"]
  spec.require_paths = ["lib"]
  spec.extensions = ["ext/precono_native/extconf.rb"]

  spec.required_ruby_version = ">= 3.1.0"

  spec.add_development_dependency "rake", ">= 13.0"
  spec.add_development_dependency "rspec", ">= 3.12"
  spec.add_development_dependency "rbs", ">= 3.0"
  spec.add_development_dependency "rake-compiler", ">= 1.2"
  spec.add_development_dependency "rb_sys", ">= 0.9"
  spec.add_development_dependency "rubocop", ">= 1.0"
end
