# frozen_string_literal: true

require "precono"

abort "native core not loaded" unless Precono::Native::LOADED
abort "schema version mismatch" unless Precono::Native.schema_version == Precono::SCHEMA_VERSION

diagnostic = Precono::Diagnostic.new(
  code: "ACME_PARSE_ERROR", severity: "error", message: "m", source: "acme"
)
abort "unexpected validation errors" unless Precono.validate("diagnostic", diagnostic.to_h).empty?
unless Precono.canonical_json({ "b" => 1, "a" => 2 }) == '{"a":2,"b":1}'
  abort "unexpected canonical JSON"
end

puts "precono #{Precono::VERSION} native #{Precono::Native.schema_version} on #{RUBY_PLATFORM}"
