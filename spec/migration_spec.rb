# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe Precono::Migration do
  it "deep-copies the input document" do
    input = {
      "schema_version" => "0.1.0",
      "code" => "ACME_PARSE_ERROR",
      "severity" => "error",
      "message" => "Bad token",
      "source" => "acme",
      "location" => { "document" => "a.adoc", "span" => { "start" => 1, "end" => 3 } }
    }
    snapshot = JSON.parse(JSON.generate(input))
    output = Precono.migrate(input)

    expect(input).to eq(snapshot)
    output["message"] << " changed"
    output["location"]["range"]["start"]["offset"] = 99
    expect(input).to eq(snapshot)
  end

  it "preserves existing artifact and pointer attributes" do
    input = {
      "location" => {
        "document" => "legacy.adoc",
        "artifact" => "modern.adoc",
        "element_id" => "legacy-id",
        "pointer" => "/modern",
        "pointer_scheme" => "json-pointer"
      }
    }
    expect(Precono.migrate(input)).to eq(
      "location" => {
        "artifact" => "modern.adoc",
        "pointer" => "/modern",
        "pointer_scheme" => "json-pointer"
      }
    )
  end

  it "prefers span over line and column" do
    input = {
      "location" => {
        "document" => "a.adoc",
        "span" => { "start" => 10, "end" => 20 },
        "line" => 4,
        "column" => 2
      }
    }
    expect(Precono.migrate(input)).to eq(
      "location" => {
        "artifact" => "a.adoc",
        "range" => { "start" => { "offset" => 10 }, "end" => { "offset" => 20 } }
      }
    )
  end

  it "migrates a root location object and leaves non-location roots alone" do
    root_location = { "document" => "a.adoc", "line" => 2, "acme.flag" => true }
    expect(Precono.migrate(root_location)).to eq(
      "artifact" => "a.adoc",
      "range" => {
        "start" => { "line" => 2 },
        "end" => { "line" => 2 }
      },
      "acme.flag" => true
    )

    non_location = { "document" => "keep", "line" => 2, "plain" => true }
    expect(Precono.migrate(non_location)).to eq(non_location)
  end

  it "never rewrites keys of non-location objects such as metadata" do
    input = {
      "schema_version" => "0.2.0",
      "metadata" => { "document" => "keep", "line" => 9, "schema_version" => "0.1.0" }
    }
    expect(Precono.migrate(input)).to eq(
      "schema_version" => "0.3.0",
      "metadata" => { "document" => "keep", "line" => 9, "schema_version" => "0.3.0" }
    )
  end

  it "only bumps schema_version values in the legacy 0.1/0.2 line" do
    expect(Precono.migrate("schema_version" => "0.1.9")).to eq("schema_version" => "0.3.0")
    expect(Precono.migrate("schema_version" => "0.2.10")).to eq("schema_version" => "0.3.0")
    expect(Precono.migrate("schema_version" => "0.3.0")).to eq("schema_version" => "0.3.0")
    expect(Precono.migrate("schema_version" => "0.10.0")).to eq("schema_version" => "0.10.0")
    expect(Precono.migrate("schema_version" => "1.0.0")).to eq("schema_version" => "1.0.0")
    expect(Precono.migrate("schema_version" => 0.1)).to eq("schema_version" => 0.1)
  end

  it "removes legacy keys even when coordinates are absent or not integers" do
    input = { "location" => { "document" => "a.adoc", "line" => "5", "column" => nil } }
    expect(Precono.migrate(input)).to eq("location" => { "artifact" => "a.adoc" })
  end
end
