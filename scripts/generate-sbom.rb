#!/usr/bin/env ruby
# frozen_string_literal: true

# Generates a deterministic CycloneDX 1.5 SBOM for the precono gem.
# Usage: ruby scripts/generate-sbom.rb <version.rb> <output.json>

require "json"

if ARGV.length != 2
  warn "usage: generate-sbom.rb <version.rb> <output.json>"
  exit 2
end

source = File.read(ARGV[0], encoding: "UTF-8")
version = source[/VERSION\s*=\s*"([^"]+)"/, 1]
if version.nil?
  warn "error: could not read VERSION from #{ARGV[0]}"
  exit 1
end

purl = "pkg:gem/precono@#{version}"
document = {
  "bomFormat" => "CycloneDX",
  "specVersion" => "1.5",
  "version" => 1,
  "metadata" => {
    "tools" => {
      "components" => [
        {
          "type" => "application",
          "name" => "precono-sbom-generator",
          "version" => "1.0.0"
        }
      ]
    },
    "component" => {
      "type" => "application",
      "bom-ref" => purl,
      "name" => "precono",
      "version" => version,
      "purl" => purl,
      "licenses" => [{ "license" => { "id" => "MIT" } }]
    }
  },
  "components" => [],
  "dependencies" => [{ "ref" => purl, "dependsOn" => [] }]
}
File.write(ARGV[1], JSON.pretty_generate(document) + "\n", encoding: "UTF-8")
puts "wrote #{ARGV[1]} (#{purl})"
