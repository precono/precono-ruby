# frozen_string_literal: true

require_relative "spec_helper"
require "digest"
require "json"

RSpec.describe "Derived computations" do
  let(:diagnostic_hash) do
    {
      "code" => "ACME_PARSE_ERROR",
      "severity" => "error",
      "message" => "Bad token",
      "source" => "acme",
      "location" => {
        "artifact" => "file:///work/a.adoc",
        "range" => { "start" => { "offset" => 10 }, "end" => { "offset" => 12 } }
      }
    }
  end

  let(:diagnostic) { Precono::Diagnostic.from_hash(diagnostic_hash) }

  describe ".Precono.content_key" do
    it "hashes code, location and optional input digest" do
      expected = Precono.content_key(diagnostic_hash, "ab" * 32)
      expect(Precono.content_key(diagnostic, "ab" * 32)).to eq(expected)
      expect(Precono.content_key(diagnostic)).to eq(Precono.content_key(diagnostic_hash))
      expect(expected).to match(/\A[0-9a-f]{64}\z/)
    end

    it "ignores message and severity" do
      other = diagnostic_hash.merge("message" => "Different", "severity" => "warning")
      expect(Precono.content_key(other)).to eq(Precono.content_key(diagnostic_hash))
    end
  end

  describe ".Precono.filter_by_artifacts" do
    it "keeps diagnostics whose artifact is in the list" do
      other = Precono::Diagnostic.from_hash(
        "code" => "ACME_OTHER", "severity" => "info", "message" => "No location", "source" => "acme"
      )
      collection = Precono::Diagnostics.new(diagnostics: [diagnostic, other])
      filtered = Precono.filter_by_artifacts(collection, ["file:///work/a.adoc"])

      expect(filtered).to be_a(Precono::Diagnostics)
      expect(filtered.diagnostics).to eq([diagnostic])
    end

    it "drops diagnostics without a location" do
      other = Precono::Diagnostic.from_hash(
        "code" => "ACME_OTHER", "severity" => "info", "message" => "No location", "source" => "acme"
      )
      expect(Precono.filter_by_artifacts([diagnostic, other], ["file:///work/a.adoc"])).to eq([diagnostic])
    end
  end

  describe Precono::Baseline do
    it "round-trips through JSON with sorted keys" do
      baseline = Precono::Baseline.from_json(
        '{"schema_version":"0.3.0","keys":{"bb":2,"aa":1}}'
      )
      expect(baseline.to_h).to eq("schema_version" => "0.3.0", "keys" => { "aa" => 1, "bb" => 2 })
      expect(baseline.to_json).to eq('{"schema_version":"0.3.0","keys":{"aa":1,"bb":2}}')
      expect(Precono::Baseline.from_json(baseline.to_json)).to eq(baseline)
      expect(baseline).to be_frozen
      expect(Ractor.shareable?(baseline)).to be(true)
    end

    it "rejects malformed baselines" do
      expect { Precono::Baseline.from_json('{"keys":{"aa":-1}}') }
        .to raise_error(Precono::ValidationError)
      expect { Precono::Baseline.from_json('{"schema_version":"0.3.0"}') }
        .to raise_error(Precono::ValidationError)
    end

    it "diffs a run against baseline keys" do
      new_key = Precono.content_key(diagnostic)
      baseline = Precono::Baseline.new(keys: { new_key => 1, "old" => 3 })
      diff = baseline.diff([diagnostic, diagnostic])

      expect(diff).to eq(
        "new" => [],
        "resolved" => ["old"],
        "unchanged" => [new_key],
        "counts" => { new_key => 2 }
      )
    end

    it "updates the baseline from a run" do
      new_key = Precono.content_key(diagnostic)
      baseline = Precono::Baseline.new(keys: { "old" => 3 })
      updated = baseline.update([diagnostic])

      expect(updated.to_h).to eq("schema_version" => "0.3.0", "keys" => { new_key => 1 })
    end
  end

  describe ".Precono.escalate_multiplicity" do
    it "escalates every occurrence of a repeated content key by its total count" do
      hint = Precono::Diagnostic.from_hash(
        "code" => "ACME_HINT", "severity" => "hint", "message" => "Hint", "source" => "acme"
      )
      single = Precono::Diagnostic.from_hash(
        "code" => "ACME_SINGLE", "severity" => "info", "message" => "Once", "source" => "acme"
      )
      result = Precono.escalate_multiplicity([hint, single, hint])

      expect(result.map(&:severity)).to eq(%w[info info info])
      expect(result[0].code).to eq("ACME_HINT")
    end

    it "caps escalation at error and accepts an input digest" do
      notice = Precono::Diagnostic.from_hash(
        "code" => "ACME_NOTICE", "severity" => "info", "message" => "No location", "source" => "acme"
      )
      result = Precono.escalate_multiplicity([notice, notice, notice, notice], "ab" * 32)
      expect(result.map(&:severity)).to eq(%w[error error error error])
    end
  end

  describe ".Precono.attestation" do
    it "builds an in-toto statement from a Diagnostics model" do
      collection = Precono::Diagnostics.new(diagnostics: [diagnostic])
      statement = Precono.attestation(
        collection,
        tool: { "name" => "acme", "version" => "1.2.3" },
        input_digest: "ab" * 32
      )
      digest = Digest::SHA256.hexdigest(Precono.canonical_json(collection.to_h))

      expect(statement["_type"]).to eq("https://in-toto.io/Statement/v1")
      expect(statement["subject"]).to eq(
        [{ "name" => "precono-diagnostics", "digest" => { "sha256" => digest } }]
      )
      expect(statement["predicate"]).to include(
        "schema_version" => "0.3.0",
        "input_digest" => { "algorithm" => "sha256", "value" => "ab" * 32 },
        "diagnostic_count" => 1,
        "content_keys" => [Precono.content_key(diagnostic)]
      )
    end
  end

  describe ".Precono.profile_digest" do
    it "excludes the top-level signature member" do
      profile = {
        "profile" => "digest",
        "schema_version" => "0.3.0",
        "source" => "digest",
        "codes" => { "DIGEST_CODE" => { "source" => "digest", "summary" => "A code." } }
      }
      signed = profile.merge(
        "signature" => { "algorithm" => "ed25519", "keyid" => "k1", "value" => "c2ln" }
      )
      expect(Precono.profile_digest(profile)).to eq(Precono.profile_digest(signed))
      expect(Precono.profile_digest(profile)).to match(/\A[0-9a-f]{64}\z/)
    end
  end

  describe ".Precono.describe_profile" do
    it "summarises a profile with defaults and sorted names" do
      profile = {
        "profile" => "acme",
        "source" => "acme",
        "schema_version" => "0.3.0",
        "code_prefixes" => ["ACME_"],
        "codes" => {
          "ACME_B" => { "source" => "acme", "summary" => "B." },
          "ACME_A" => { "source" => "acme", "summary" => "A." }
        },
        "extensions" => {
          "acme.z" => { "type" => "string" },
          "acme.a" => { "type" => "string" }
        },
        "channels" => [
          { "name" => "acme.second", "level" => "info", "source" => "acme" },
          { "name" => "acme.first", "level" => "info", "source" => "acme" }
        ]
      }
      expect(Precono.describe_profile(profile)).to eq(
        "profile" => "acme",
        "profile_version" => "0.3.0",
        "source" => "acme",
        "schema_version" => "0.3.0",
        "codes" => %w[ACME_A ACME_B],
        "channels" => %w[acme.second acme.first],
        "extensions" => %w[acme.a acme.z],
        "code_prefixes" => ["ACME_"]
      )
    end
  end

  describe Precono::Registry do
    let(:lifecycle) do
      {
        "profile" => "lifecycle",
        "schema_version" => "0.3.0",
        "source" => "lifecycle",
        "codes" => {
          "LIFECYCLE_NEW" => { "source" => "lifecycle", "summary" => "New.",
                               "aliases" => ["LIFECYCLE_LEGACY"] },
          "LIFECYCLE_OLD" => { "source" => "lifecycle", "summary" => "Old.",
                               "deprecated" => true, "replacement" => "LIFECYCLE_NEW" }
        }
      }
    end

    subject(:registry) { described_class.new([lifecycle]) }

    it "resolves declared codes and aliases" do
      expect(registry.resolve_code("LIFECYCLE_NEW")).to eq("LIFECYCLE_NEW")
      expect(registry.resolve_code("LIFECYCLE_LEGACY")).to eq("LIFECYCLE_NEW")
      expect(registry.resolve_code("LIFECYCLE_UNKNOWN")).to be_nil
    end

    it "describes a profile" do
      expect(registry.describe_profile(lifecycle)).to include(
        "profile" => "lifecycle",
        "codes" => %w[LIFECYCLE_NEW LIFECYCLE_OLD],
        "channels" => [],
        "extensions" => []
      )
    end

    it "validates codes strictly only when requested" do
      unknown = { "code" => "LIFECYCLE_OTHER", "severity" => "warning",
                  "message" => "m", "source" => "lifecycle" }
      deprecated = { "code" => "LIFECYCLE_OLD", "severity" => "warning",
                     "message" => "m", "source" => "lifecycle" }

      expect(registry.validate("diagnostic", unknown)).to be_empty
      expect(registry.validate("diagnostic", unknown, strict: true)
        .map { |v| [v.pointer, v.keyword] }).to include(["/code", "unknown_code"])
      expect(registry.validate("diagnostic", deprecated, strict: true)
        .map { |v| [v.pointer, v.keyword] }).to include(["/code", "deprecated_code"])
    end
  end
end
