# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe Precono::Diagnostic do
  let(:minimal) do
    {
      "code" => "ACME_PARSE_ERROR",
      "severity" => "error",
      "message" => "Unexpected token at line 1",
      "source" => "acme"
    }
  end

  it "constructs from keyword arguments and applies the schema_version default" do
    diagnostic = described_class.new(
      code: "ACME_PARSE_ERROR",
      severity: "error",
      message: "Unexpected token at line 1",
      source: "acme"
    )
    expect(diagnostic.schema_version).to eq("0.3.0")
    expect(diagnostic).to be_frozen
    expect(diagnostic.to_h).to eq("schema_version" => "0.3.0", "code" => "ACME_PARSE_ERROR",
                                  "severity" => "error", "message" => "Unexpected token at line 1",
                                  "source" => "acme")
  end

  it "raises ValidationError on invalid attributes" do
    expect do
      described_class.new(code: "bad code", severity: "error", message: "m", source: "acme")
    end.to raise_error(Precono::ValidationError) do |error|
      expect(error.violations.map { |v| [v.pointer, v.keyword] }).to include(["/code", "pattern"])
    end
  end

  it "raises ValidationError when a required attribute is missing at parse time" do
    expect { described_class.from_hash(minimal.except("code")) }
      .to raise_error(Precono::ValidationError) do |error|
        expect(error.violations.map { |v| [v.pointer, v.keyword] }).to include(["/code", "required"])
      end
  end

  it "parses nested location, related diagnostics and notes" do
    diagnostic = described_class.from_hash(
      minimal.merge(
        "location" => {
          "artifact" => "sources/a.adoc",
          "range" => { "start" => { "offset" => 0 }, "end" => { "offset" => 4 } }
        },
        "related" => [{ "code" => "ACME_ITEM_NOT_FOUND", "message" => "See also" }],
        "notes" => ["Note one."]
      )
    )
    expect(diagnostic.location).to be_a(Precono::Location)
    expect(diagnostic.location.range).to be_a(Precono::Range)
    expect(diagnostic.location.range.end.offset).to eq(4)
    expect(diagnostic.related.first).to be_a(Precono::RelatedDiagnostic)
    expect(diagnostic.related.first.code).to eq("ACME_ITEM_NOT_FOUND")
    expect(diagnostic.notes).to eq(["Note one."])
  end

  it "captures unknown fields in unmapped and writes them back at the top level" do
    diagnostic = described_class.from_hash(minimal.merge("future_flag" => true, "unmapped" => { "alpha" => 1 }))
    expect(diagnostic.unmapped).to eq("future_flag" => true, "alpha" => 1)
    expect(diagnostic.to_h).to eq(minimal.merge("schema_version" => "0.3.0", "future_flag" => true, "alpha" => 1))
    expect(diagnostic.to_h).not_to have_key("unmapped")
  end

  it "round-trips through JSON" do
    diagnostic = described_class.from_hash(minimal)
    expect(described_class.from_json(diagnostic.to_json)).to eq(diagnostic)
  end

  it "serializes status, correlation_id and metadata" do
    diagnostic = described_class.from_hash(
      minimal.merge("status" => "resolved", "correlation_id" => "id-1", "metadata" => { "acme.record_id" => "ISO 1" })
    )
    expect(diagnostic.to_h).to include(
      "status" => "resolved",
      "correlation_id" => "id-1",
      "metadata" => { "acme.record_id" => "ISO 1" }
    )
  end
end
