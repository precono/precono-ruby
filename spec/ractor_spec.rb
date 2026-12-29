# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe "Ractor safety" do
  def ractor_value(ractor)
    ractor.respond_to?(:value) ? ractor.value : ractor.take
  end

  let(:diagnostic_hash) do
    {
      "code" => "VALIDATE_XREF_UNRESOLVED",
      "severity" => "warning",
      "message" => "Unresolved cross-reference.",
      "source" => "globex",
      "location" => {
        "artifact" => "file:///home/user/sources/a.adoc",
        "range" => { "start" => { "offset" => 10 }, "end" => { "offset" => 20 } },
        "pointer" => "clause-5",
        "pointer_scheme" => "element-id"
      },
      "notes" => ["Check the anchor name."],
      "metadata" => { "globex.document_type" => "article" },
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
    expect(Ractor.shareable?(diagnostic.location.range)).to be(true)
    expect(Ractor.shareable?(diagnostic.notes)).to be(true)
    expect(Ractor.shareable?(diagnostic.metadata)).to be(true)
  end

  it "produces shareable channels, log events and diagnostics collections" do
    channel = Precono::Channel.from_hash("name" => "globex.compile", "level" => "info", "source" => "globex")
    event = Precono::LogEvent.from_hash(
      "timestamp" => "2026-12-29T02:00:00Z",
      "channel" => "globex.compile",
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
    expect(Ractor.shareable?(Precono::CLASSIFICATIONS)).to be(true)
    expect(Ractor.shareable?(Precono::APPLICABILITIES)).to be(true)
  end

  it "produces shareable 0.3.0 attributes and stream envelopes" do
    diagnostic = Precono::Diagnostic.from_hash(
      diagnostic_hash.merge(
        "classification" => "internal",
        "fix" => {
          "applicability" => "safe",
          "edits" => [{ "location" => { "artifact" => "file:///a.adoc" }, "replacement" => "x" }]
        }
      )
    )
    diagnostics = Precono::Diagnostics.from_hash(
      "diagnostics" => [diagnostic_hash],
      "provenance" => {
        "tool" => { "name" => "acme" },
        "schema_version" => "0.3.0",
        "input_digest" => { "algorithm" => "sha256", "value" => "a" * 64 }
      }
    )
    envelope = Precono::StreamEnvelope.from_hash("seq" => 0, "message" => diagnostic_hash)
    policy = Precono.parse_policy("filter" => "globex=warn", "escalations" => [
                                    { "selector" => "globex", "severity" => "error" }
                                  ])

    expect([diagnostic, diagnostics, envelope, policy].all? { |value| Ractor.shareable?(value) })
      .to be(true)
    expect(Ractor.shareable?(diagnostic.fix)).to be(true)
    expect(Ractor.shareable?(diagnostics.provenance)).to be(true)
    expect(Ractor.shareable?(envelope.message)).to be(true)
  end

  it "can be moved to another Ractor and serialized there" do
    diagnostic = Precono::Diagnostic.from_hash(diagnostic_hash)
    ractor = Ractor.new(diagnostic) { |value| [value.code, value.to_h, value.unmapped] }
    code, hash, unmapped = ractor_value(ractor)
    expect(code).to eq("VALIDATE_XREF_UNRESOLVED")
    expect(hash).to eq(diagnostic.to_h)
    expect(unmapped).to eq({})
  end

  it "validates and parses inside a Ractor" do
    ractor = Ractor.new do
      input = {
        "code" => "ACME_PARSE_ERROR",
        "severity" => "error",
        "message" => "Bad record",
        "source" => "acme"
      }
      [Precono.validate("diagnostic", input), Precono::Diagnostic.from_hash(input).schema_version]
    end
    violations, schema_version = ractor_value(ractor)
    expect(violations).to be_empty
    expect(schema_version).to eq("0.3.0")
  end
end
