# frozen_string_literal: true

# Guard the platform-gem matrix: every native platform gem must carry the
# compiled extension for each cross-built Ruby ABI and must not request an
# install-time build (the ruby-platform source gem is the pure-Ruby fallback).
require "rubygems/package"

RUBY_VERSIONS = %w[3.1 3.2 3.3 3.4 4.0 4.1].freeze
# Windows ARM64 Ruby builds only exist for 3.4 and newer.
EXTENSION_VERSIONS = {
  "aarch64-mingw-ucrt" => %w[3.4 4.0 4.1]
}.freeze

patterns = ARGV
gems = patterns.flat_map do |pattern|
  File.directory?(pattern) ? Dir.glob(File.join(pattern, "*.gem")) : Dir.glob(pattern)
end
abort "guard: no gem matches #{patterns.join(" ")}" if gems.empty?

failures = gems.flat_map do |gem|
  spec = Gem::Package.new(gem).spec
  platform = spec.platform.to_s
  next [] if platform == "ruby"

  unless spec.extensions.empty?
    next ["::error file=#{gem}::#{File.basename(gem)} requests install-time build: #{spec.extensions.inspect}"]
  end
  unless spec.runtime_dependencies.empty?
    next ["::error file=#{gem}::#{File.basename(gem)} has runtime dependencies: #{spec.runtime_dependencies.map(&:name).join(", ")}"]
  end

  extension = platform.include?("darwin") ? "bundle" : "so"
  versions = EXTENSION_VERSIONS.fetch(platform, RUBY_VERSIONS)
  expected = versions.map { |version| "lib/precono/#{version}/precono_native.#{extension}" }
  missing = expected.reject { |path| spec.files.include?(path) }
  if missing.empty?
    puts "guard: #{File.basename(gem)} carries precono_native.#{extension} for Ruby #{versions.join(", ")}"
    next []
  end

  carried = spec.files.grep(/precono_native/).join(" ")
  carried = "no native files" if carried.empty?
  missing.map do |path|
    "::error file=#{gem}::#{File.basename(gem)} lacks #{path}; carried: #{carried}"
  end
end

puts failures
exit(failures.empty? ? 0 : 1)
