# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe Precono::Registry do
  profile_doc = JSON.parse(File.read(File.expand_path("../testsuite/vectors/profiles.json", __dir__)))
  let(:acme) { profile_doc["profiles"]["acme"] }
  let(:globex) { profile_doc["profiles"]["globex"] }

  subject(:registry) { described_class.new([acme, globex]) }

  it "aggregates sources from the registered profiles" do
    expect(registry.sources).to contain_exactly("acme", "globex")
  end

  it "merges the code dictionaries of the registered profiles" do
    expect(registry.codes.keys).to include("ACME_PARSE_ERROR", "GLOBEX_COMPILE_ERROR", "DOC_XREF_UNRESOLVED")
  end

  it "merges extension declarations" do
    expect(registry.extensions.keys).to include("acme.record_id", "globex.document_type", "globex.profile")
  end

  it "collects declared channels" do
    expect(registry.channels.map { |channel| channel["name"] }).to contain_exactly("acme.parse", "globex.compile")
  end

  it "accepts a diagnostic that belongs to a registered profile" do
    violations = registry.validate("diagnostic", {
      "code" => "ACME_PARSE_ERROR",
      "severity" => "error",
      "message" => "Parse failed.",
      "source" => "acme",
      "metadata" => { "acme.record_id" => "REC-12345" }
    })
    expect(violations).to be_empty
  end

  it "rejects an unregistered source" do
    violations = registry.validate("diagnostic", {
      "code" => "UNREGISTERED_TERM_NOT_FOUND",
      "severity" => "warning",
      "message" => "Term not found.",
      "source" => "unregistered"
    })
    expect(violations.map { |v| [v.pointer, v.keyword] }).to include(["/source", "unregistered_source"])
  end

  it "rejects a code outside the source's namespace" do
    violations = registry.validate("diagnostic", {
      "code" => "GLOBEX_COMPILE_ERROR",
      "severity" => "error",
      "message" => "Compile failed.",
      "source" => "acme"
    })
    expect(violations.map { |v| [v.pointer, v.keyword] }).to include(["/code", "namespace"])
  end

  it "rejects an undeclared namespaced metadata extension" do
    violations = registry.validate("diagnostic", {
      "code" => "ACME_PARSE_ERROR",
      "severity" => "error",
      "message" => "Parse failed.",
      "source" => "acme",
      "metadata" => { "acme.unknown_extension" => "x" }
    })
    expect(violations.map { |v| [v.pointer, v.keyword] })
      .to include(["/metadata/acme.unknown_extension", "undeclared_extension"])
  end

  it "is frozen after construction" do
    expect(registry).to be_frozen
  end
end
