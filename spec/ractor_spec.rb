# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe "Ractor safety" do
  def ractor_value(ractor)
    ractor.respond_to?(:value) ? ractor.value : ractor.take
  end

  let(:diagnostic_hash) do
    {
      "code" => "STANDOC_XREF_UNRESOLVED",
      "severity" => "warning",
      "message" => "Unresolved cross-reference.",
      "source" => "metanorma",
      "location" => {
        "document" => "sources/a.adoc",
        "line" => 42,
        "column" => 3,
        "span" => { "start" => 10, "end" => 20 }
      },
      "notes" => ["Check the anchor name."],
      "metadata" => { "metanorma.document_type" => "article" },
      "correlation_id" => "id-1"
    }
  end

  it "produces frozen, Ractor-shareable diagnostics" do
    diagnostic = Precono::Diagnostic.from_hash(diagnostic_hash)
    expect(diagnostic).to be_frozen
    expect(Ractor.shareable?(diagnostic)).to be(true)
  end

  it "produces shareable nested value objects and collections" do
    diagnostic = Precono::Diagnostic.from_hash(diagnostic_hash)
    expect(Ractor.shareable?(diagnostic.location)).to be(true)
    expect(Ractor.shareable?(diagnostic.location.span)).to be(true)
    expect(Ractor.shareable?(diagnostic.notes)).to be(true)
    expect(Ractor.shareable?(diagnostic.metadata)).to be(true)
  end

  it "produces shareable channels, log events and diagnostics collections" do
    channel = Precono::Channel.from_hash("name" => "metanorma.compile", "level" => "info", "source" => "metanorma")
    event = Precono::LogEvent.from_hash(
      "timestamp" => "2026-12-29T02:00:00Z",
      "channel" => "metanorma.compile",
      "level" => "info",
      "attributes" => { "duration_ms" => 1200 }
    )
    diagnostics = Precono::Diagnostics.from_hash("diagnostics" => [diagnostic_hash])
    expect([channel, event, diagnostics].all? { |value| Ractor.shareable?(value) }).to be(true)
  end

  it "exposes shareable enum vocabularies" do
    expect(Ractor.shareable?(Precono::SEVERITIES)).to be(true)
    expect(Ractor.shareable?(Precono::LEVELS)).to be(true)
    expect(Ractor.shareable?(Precono::STATUSES)).to be(true)
  end

  it "can be moved to another Ractor and serialized there" do
    diagnostic = Precono::Diagnostic.from_hash(diagnostic_hash)
    ractor = Ractor.new(diagnostic) { |value| [value.code, value.to_h, value.unmapped] }
    code, hash, unmapped = ractor_value(ractor)
    expect(code).to eq("STANDOC_XREF_UNRESOLVED")
    expect(hash).to eq(diagnostic.to_h)
    expect(unmapped).to eq({})
  end

  it "validates and parses inside a Ractor" do
    ractor = Ractor.new do
      input = {
        "code" => "RELATON_PARSE_ERROR",
        "severity" => "error",
        "message" => "Bad record",
        "source" => "relaton"
      }
      [Precono.validate("diagnostic", input), Precono::Diagnostic.from_hash(input).schema_version]
    end
    violations, schema_version = ractor_value(ractor)
    expect(violations).to be_empty
    expect(schema_version).to eq("0.1.0")
  end
end
