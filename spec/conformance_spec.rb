# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe "Precono conformance testsuite" do
  suite_root = File.expand_path("../testsuite", __dir__)
  manifest = JSON.parse(File.read(File.join(suite_root, "manifest.json")))
  vectors = manifest["files"].transform_values do |relative|
    JSON.parse(File.read(File.join(suite_root, relative)))
  end

  parsers = {
    "diagnostic" => Precono::Diagnostic,
    "location" => Precono::Location,
    "channel" => Precono::Channel,
    "log_event" => Precono::LogEvent,
    "diagnostics" => Precono::Diagnostics
  }.freeze

  def error_pairs(violations)
    violations.map { |violation| [violation.pointer, violation.keyword] }
  end

  it "loads the testsuite for the current schema version" do
    expect(manifest["schema_version"]).to eq(Precono::SCHEMA_VERSION)
  end

  describe "valid vectors" do
    vectors["valid"]["cases"].each do |kase|
      it "accepts #{kase['id']}" do
        expect(Precono.validate(kase["target"], kase["input"])).to be_empty
        model = parsers.fetch(kase["target"]).from_hash(kase["input"])
        expect(model).not_to be_nil
      end
    end
  end

  describe "invalid vectors" do
    vectors["invalid"]["cases"].each do |kase|
      it "rejects #{kase['id']}" do
        pairs = error_pairs(Precono.validate(kase["target"], kase["input"]))
        kase["errors"].each do |expected|
          expect(pairs).to include([expected["pointer"], expected["keyword"]])
        end
        expect { parsers.fetch(kase["target"]).from_hash(kase["input"]) }
          .to raise_error(Precono::ValidationError)
      end
    end
  end

  describe "roundtrip vectors" do
    vectors["roundtrip"]["cases"].each do |kase|
      it "round-trips #{kase['id']}" do
        klass = parsers.fetch(kase["target"])
        model = klass.from_hash(kase["input"])
        expect(model.to_h).to eq(kase["output"])
        expect(JSON.parse(model.to_json)).to eq(kase["output"])
        expect(klass.from_hash(kase["output"]).to_h).to eq(kase["output"])
      end
    end
  end

  describe "unmapped vectors" do
    vectors["unmapped"]["cases"].each do |kase|
      it "preserves unmapped fields for #{kase['id']}" do
        klass = parsers.fetch(kase["target"])
        model = klass.from_hash(kase["input"])
        expect(model.unmapped).to eq(kase["unmapped"])
        expect(model.to_h).to eq(kase["output"])
      end
    end
  end

  describe "jsonld vectors" do
    vectors["jsonld"]["cases"].each do |kase|
      it "round-trips JSON-LD keywords for #{kase['id']}" do
        klass = parsers.fetch(kase["target"])
        model = klass.from_hash(kase["input"])
        expect(model.to_h).to eq(kase["output"])
        expect(model.unmapped).to eq({})
        expect(klass.from_hash(kase["output"]).to_h).to eq(kase["output"])
      end
    end
  end

  describe "canonical vectors" do
    vectors["canonical"]["cases"].each do |kase|
      it "canonicalizes #{kase['id']}" do
        expect(Precono.canonical_json(kase["input"])).to eq(kase["output"])
      end
    end
  end

  describe "enum vectors" do
    vectors["enums"]["enums"].each do |name, entry|
      it "exposes the #{name} vocabulary" do
        actual = {
          "severity" => Precono::SEVERITIES,
          "level" => Precono::LEVELS,
          "status" => Precono::STATUSES
        }.fetch(name)
        expect(actual).to eq(entry["accepted"])

        entry["rejected"].each do |rejected|
          target, input, pointer = case name
                                   when "severity"
                                     ["diagnostic", { "code" => "ACME_PARSE_ERROR", "severity" => rejected,
                                                      "message" => "m", "source" => "acme" }, "/severity"]
                                   when "status"
                                     ["diagnostic", { "code" => "ACME_PARSE_ERROR", "severity" => "error",
                                                      "message" => "m", "source" => "acme", "status" => rejected }, "/status"]
                                   else
                                     ["channel", { "name" => "globex.compile", "level" => rejected,
                                                   "source" => "globex" }, "/level"]
                                   end
          expect(error_pairs(Precono.validate(target, input))).to include([pointer, "enum"])
        end
      end
    end
  end

  describe "profile vectors" do
    profile_doc = vectors["profiles"]

    profile_doc["cases"].each do |kase|
      it "handles #{kase['id']}" do
        violations = if kase["validate"] == "profile"
                       profile = if kase["profile"].is_a?(String)
                                   profile_doc["profiles"].fetch(kase["profile"])
                                 else
                                   kase["profile"]
                                 end
                       Precono.validate_profile(profile)
                     else
                       profiles = kase["profile_refs"].map { |ref| profile_doc["profiles"].fetch(ref) }
                       Precono.validate_with_registry(kase["target"], kase["input"], profiles)
                     end
        pairs = error_pairs(violations)
        kase["errors"].each do |expected|
          expect(pairs).to include([expected["pointer"], expected["keyword"]])
        end
        expect(pairs).to be_empty if kase["errors"].empty?
      end
    end
  end
end
