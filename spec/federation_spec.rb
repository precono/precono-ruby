# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe Precono::Federation do
  let(:base_profile) do
    {
      "profile" => "acme",
      "source" => "acme",
      "schema_version" => "0.3.0",
      "code_prefixes" => ["ACME_"]
    }
  end

  let(:signed_profile) do
    base_profile.merge(
      "signature" => { "algorithm" => "ed25519", "keyid" => "key-1", "value" => "c2lnbmF0dXJl" }
    )
  end

  describe "negotiate_schema" do
    it "returns the highest common major.minor compared numerically" do
      expect(Precono.negotiate_schema(%w[0.9.0 0.10.0], %w[0.10.0 0.9.0])).to eq("0.10")
    end

    it "ignores malformed and non-string versions" do
      expect(Precono.negotiate_schema(["0.3.0", "bad", "0.3", 42, nil], ["0.3.0"])).to eq("0.3")
    end

    it "returns nil when there is no overlap" do
      expect(Precono.negotiate_schema(["1.0.0"], ["0.3.0"])).to be_nil
      expect(Precono.negotiate_schema([], ["0.3.0"])).to be_nil
    end
  end

  describe "profile_trust" do
    let(:digest) { Precono.profile_digest(signed_profile) }

    it "reports an unsigned profile even when its keyid would be revoked" do
      expect(Precono.profile_trust(base_profile, { "key-1" => digest }, ["key-1"])).to eq("unsigned")
    end

    it "gives revoked precedence over unknown_key and digest_mismatch" do
      profile = base_profile.merge(
        "signature" => { "algorithm" => "ed25519", "keyid" => "key-x", "value" => "c2ln" }
      )
      expect(Precono.profile_trust(profile, {}, ["key-x"])).to eq("revoked")
    end

    it "reports unknown_key when the keyid is not pinned" do
      expect(Precono.profile_trust(signed_profile, {}, [])).to eq("unknown_key")
    end

    it "reports digest_mismatch against a wrong pin" do
      expect(Precono.profile_trust(signed_profile, { "key-1" => "0" * 64 }, []))
        .to eq("digest_mismatch")
    end

    it "compares the pinned digest case-insensitively" do
      expect(Precono.profile_trust(signed_profile, { "key-1" => digest.upcase }, []))
        .to eq("trusted")
    end
  end
end
