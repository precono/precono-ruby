# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe Precono::Diagnostic do
  let(:minimal) do
    {
      "code" => "RELATON_PARSE_ERROR",
      "severity" => "error",
      "message" => "Unexpected token at line 1",
      "source" => "relaton"
    }
  end

  it "constructs from keyword arguments and applies the schema_version default" do
    diagnostic = described_class.new(
      code: "RELATON_PARSE_ERROR",
      severity: "error",
      message: "Unexpected token at line 1",
      source: "relaton"
    )
    expect(diagnostic.schema_version).to eq("0.1.0")
    expect(diagnostic).to be_frozen
    expect(diagnostic.to_h).to eq("schema_version" => "0.1.0", "code" => "RELATON_PARSE_ERROR",
                                  "severity" => "error", "message" => "Unexpected token at line 1",
                                  "source" => "relaton")
  end

  it "raises ValidationError on invalid attributes" do
    expect do
      described_class.new(code: "bad code", severity: "error", message: "m", source: "relaton")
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
        "location" => { "document" => "sources/a.adoc", "line" => 3, "span" => { "start" => 0, "end" => 4 } },
        "related" => [{ "code" => "RELATON_ITEM_NOT_FOUND", "message" => "See also" }],
        "notes" => ["Note one."]
      )
    )
    expect(diagnostic.location).to be_a(Precono::Location)
    expect(diagnostic.location.span).to be_a(Precono::Span)
    expect(diagnostic.location.span.end).to eq(4)
    expect(diagnostic.related.first).to be_a(Precono::RelatedDiagnostic)
    expect(diagnostic.related.first.code).to eq("RELATON_ITEM_NOT_FOUND")
    expect(diagnostic.notes).to eq(["Note one."])
  end

  it "captures unknown fields in unmapped and writes them back at the top level" do
    diagnostic = described_class.from_hash(minimal.merge("future_flag" => true, "unmapped" => { "alpha" => 1 }))
    expect(diagnostic.unmapped).to eq("future_flag" => true, "alpha" => 1)
    expect(diagnostic.to_h).to eq(minimal.merge("schema_version" => "0.1.0", "future_flag" => true, "alpha" => 1))
    expect(diagnostic.to_h).not_to have_key("unmapped")
  end

  it "round-trips through JSON" do
    diagnostic = described_class.from_hash(minimal)
    expect(described_class.from_json(diagnostic.to_json)).to eq(diagnostic)
  end

  it "serializes status, correlation_id and metadata" do
    diagnostic = described_class.from_hash(
      minimal.merge("status" => "resolved", "correlation_id" => "id-1", "metadata" => { "relaton.bibitem_id" => "ISO 1" })
    )
    expect(diagnostic.to_h).to include(
      "status" => "resolved",
      "correlation_id" => "id-1",
      "metadata" => { "relaton.bibitem_id" => "ISO 1" }
    )
  end
end
