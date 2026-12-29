# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe Precono::Registry do
  profile_doc = JSON.parse(File.read(File.expand_path("../testsuite/vectors/profiles.json", __dir__)))
  let(:relaton) { profile_doc["profiles"]["relaton"] }
  let(:metanorma) { profile_doc["profiles"]["metanorma"] }

  subject(:registry) { described_class.new([relaton, metanorma]) }

  it "aggregates sources from the registered profiles" do
    expect(registry.sources).to contain_exactly("relaton", "metanorma")
  end

  it "merges the code dictionaries of the registered profiles" do
    expect(registry.codes.keys).to include("RELATON_PARSE_ERROR", "METANORMA_COMPILE_ERROR", "ISO_XREF_UNRESOLVED")
  end

  it "merges extension declarations" do
    expect(registry.extensions.keys).to include("relaton.bibitem_id", "metanorma.document_type", "metanorma.flavor")
  end

  it "collects declared channels" do
    expect(registry.channels.map { |channel| channel["name"] }).to contain_exactly("relaton.parse", "metanorma.compile")
  end

  it "accepts a diagnostic that belongs to a registered profile" do
    violations = registry.validate("diagnostic", {
      "code" => "RELATON_PARSE_ERROR",
      "severity" => "error",
      "message" => "Parse failed.",
      "source" => "relaton",
      "metadata" => { "relaton.bibitem_id" => "ISO 12345" }
    })
    expect(violations).to be_empty
  end

  it "rejects an unregistered source" do
    violations = registry.validate("diagnostic", {
      "code" => "GLOSSARIST_TERM_NOT_FOUND",
      "severity" => "warning",
      "message" => "Term not found.",
      "source" => "glossarist"
    })
    expect(violations.map { |v| [v.pointer, v.keyword] }).to include(["/source", "unregistered_source"])
  end

  it "rejects a code outside the source's namespace" do
    violations = registry.validate("diagnostic", {
      "code" => "METANORMA_COMPILE_ERROR",
      "severity" => "error",
      "message" => "Compile failed.",
      "source" => "relaton"
    })
    expect(violations.map { |v| [v.pointer, v.keyword] }).to include(["/code", "namespace"])
  end

  it "rejects an undeclared namespaced metadata extension" do
    violations = registry.validate("diagnostic", {
      "code" => "RELATON_PARSE_ERROR",
      "severity" => "error",
      "message" => "Parse failed.",
      "source" => "relaton",
      "metadata" => { "relaton.unknown_extension" => "x" }
    })
    expect(violations.map { |v| [v.pointer, v.keyword] })
      .to include(["/metadata/relaton.unknown_extension", "undeclared_extension"])
  end

  it "is frozen after construction" do
    expect(registry).to be_frozen
  end
end
