# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe "Native core delegation and fallbacks" do
  it "raises ArgumentError for an unknown validation target" do
    expect { Precono.validate("bogus", {}) }.to raise_error(ArgumentError, /unknown Precono target/)
  end

  it "falls back for values outside the Rust JSON number range" do
    input = {
      "code" => "ACME_PARSE_ERROR",
      "severity" => "error",
      "message" => "m",
      "source" => "acme",
      "future_field" => 10**400
    }
    expect(Precono.validate("diagnostic", input)).to eq([])
  end

  it "canonicalizes numbers with the Rust core when available" do
    expect(Precono.canonical_json({ "b" => 6e86, "a" => 1 })).to eq('{"a":1,"b":6e+86}')
  end
end
