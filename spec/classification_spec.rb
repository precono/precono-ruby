# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe "Data classification and redaction" do
  let(:secret_diagnostic) do
    Precono::Diagnostic.new(
      code: "ACME_SECRET",
      severity: "error",
      message: "token=abc",
      source: "acme",
      classification: "secret",
      notes: ["sensitive note"],
      metadata: { "acme.record_id" => "REC-1", "plain" => "x" },
      location: {
        "artifact" => "file:///a.adoc",
        "context" => "secret context",
        "metanorma.element_id" => "clause-5"
      }
    )
  end

  let(:internal_diagnostic) do
    Precono::Diagnostic.new(
      code: "ACME_INTERNAL",
      severity: "warning",
      message: "internal message",
      source: "acme",
      classification: "internal",
      metadata: { "acme.record_id" => "REC-2", "plain" => "kept" },
      location: {
        "artifact" => "file:///a.adoc",
        "metanorma.element_id" => "clause-6"
      }
    )
  end

  let(:extensions) do
    {
      "acme.record_id" => { "type" => "string", "classification" => "internal" },
      "metanorma.element_id" => { "type" => "string", "classification" => "private" }
    }
  end

  describe Precono::Classification do
    it "orders labels least to most restrictive" do
      expect(described_class::LABELS).to eq(%w[public internal private secret])
    end

    it "resolves the most restrictive label, ignoring nil" do
      expect(described_class.most_restrictive("public", "secret", "internal")).to eq("secret")
      expect(described_class.most_restrictive(nil, "private")).to eq("private")
      expect(described_class.most_restrictive(nil)).to be_nil
      expect(Precono.most_restrictive_classification("internal", "public")).to eq("internal")
    end

    it "compares labels against a maximum" do
      expect(described_class.exceeds?("secret", "internal")).to be(true)
      expect(described_class.exceeds?("internal", "internal")).to be(false)
      expect(described_class.exceeds?("public", "public")).to be(false)
      expect(described_class.exceeds?(nil, "public")).to be(false)
      expect(described_class.exceeds?("secret", nil)).to be(false)
    end

    it "rejects unknown labels" do
      expect { described_class.most_restrictive("confidential") }.to raise_error(ArgumentError)
      expect { described_class.exceeds?("confidential", "public") }.to raise_error(ArgumentError)
    end
  end

  describe Precono::Redaction do
    it "redacts everything above the maximum when the message itself exceeds it" do
      redacted = Precono.redact(secret_diagnostic, max_classification: "internal", extensions: extensions)
      hash = redacted.to_h

      expect(redacted).to be_a(Precono::Diagnostic)
      expect(hash["message"]).to eq("[redacted]")
      expect(hash["notes"]).to eq(["[redacted]"])
      expect(hash["location"]["context"]).to eq("[redacted]")
      expect(hash["location"]["artifact"]).to eq("file:///a.adoc")
      expect(hash["location"]["metanorma.element_id"]).to eq("[redacted]")
      expect(hash["metadata"]).to eq("acme.record_id" => "[redacted]", "plain" => "[redacted]")
      expect(hash["classification"]).to eq("secret")
    end

    it "leaves values at or below the maximum intact" do
      redacted = Precono.redact(secret_diagnostic, max_classification: "secret", extensions: extensions)
      expect(redacted.to_h).to eq(secret_diagnostic.to_h)
    end

    it "redacts extension values whose declared classification exceeds the maximum" do
      redacted = Precono.redact(internal_diagnostic, max_classification: "internal", extensions: extensions)
      hash = redacted.to_h

      expect(hash["message"]).to eq("internal message")
      expect(hash["metadata"]).to eq("acme.record_id" => "REC-2", "plain" => "kept")
      expect(hash["location"]).to eq("artifact" => "file:///a.adoc",
                                     "metanorma.element_id" => "[redacted]")
    end

    it "accepts plain label strings in extension declarations" do
      redacted = Precono.redact(internal_diagnostic, max_classification: "internal",
                                                     extensions: { "acme.record_id" => "private" })
      expect(redacted.to_h["metadata"]["acme.record_id"]).to eq("[redacted]")
      expect(redacted.to_h["metadata"]["plain"]).to eq("kept")
    end

    it "is idempotent on already-redacted diagnostics" do
      once = Precono.redact(secret_diagnostic, max_classification: "internal", extensions: extensions)
      twice = Precono.redact(once, max_classification: "internal", extensions: extensions)
      expect(twice.to_h).to eq(once.to_h)
    end

    it "redacts LogEvent bodies and attributes" do
      event = Precono::LogEvent.new(
        timestamp: "2026-12-29T02:00:00Z",
        channel: "acme.parse",
        level: "info",
        message: "secret body",
        classification: "private",
        attributes: { "acme.step" => 3, "plain" => "kept" }
      )
      redacted = Precono.redact(
        event,
        max_classification: "internal",
        extensions: { "acme.step" => { "type" => "integer", "classification" => "private" } }
      )
      expect(redacted).to be_a(Precono::LogEvent)
      expect(redacted.to_h["message"]).to eq("[redacted]")
      expect(redacted.to_h["attributes"]).to eq("acme.step" => "[redacted]", "plain" => "[redacted]")
    end

    it "resolves channel classification when redacting a LogEvent" do
      event = Precono::LogEvent.new(
        timestamp: "2026-12-29T02:00:00Z",
        channel: "acme.parse",
        level: "info",
        message: "channel-classified",
        attributes: { "plain" => "value" },
        classification: "internal"
      )
      channels = [{ "name" => "acme.parse", "level" => "info", "source" => "acme",
                    "classification" => "private" }]

      expect(Precono.message_classification(event, channels: channels)).to eq("private")
      expect(Precono.sink_allows?("internal", event, channels: channels)).to be(false)
      expect(Precono.sink_allows?("private", event, channels: channels)).to be(true)
      redacted = Precono.redact(event, max_classification: "internal", channels: channels)
      expect(redacted.to_h["message"]).to eq("[redacted]")
      expect(redacted.to_h["attributes"]).to eq("plain" => "[redacted]")
      expect(Precono.restrict_for_sink([event], max_classification: "internal",
                                                channels: channels)).to eq([])
    end

    it "redacts Channel descriptions above the maximum" do
      channel = Precono::Channel.new(name: "acme.parse", level: "info", source: "acme",
                                     description: "secret details", classification: "private")
      expect(Precono.redact(channel, max_classification: "internal").to_h["description"]).to eq("[redacted]")
      expect(Precono.redact(channel, max_classification: "private").to_h["description"]).to eq("secret details")
    end

    it "redacts Diagnostics payloads item by item" do
      collection = Precono::Diagnostics.new(diagnostics: [secret_diagnostic, internal_diagnostic])
      redacted = Precono.redact(collection, max_classification: "internal", extensions: extensions)
      expect(redacted).to be_a(Precono::Diagnostics)
      expect(redacted.diagnostics.map { |item| item.to_h["message"] })
        .to eq(["[redacted]", "internal message"])
    end

    it "redacts JSON hashes" do
      redacted = Precono.redact(secret_diagnostic.to_h, max_classification: "public",
                                                         extensions: extensions)
      expect(redacted["message"]).to eq("[redacted]")
      expect(redacted["location"]["artifact"]).to eq("file:///a.adoc")
    end

    it "restricts messages for a sink by dropping those above the maximum" do
      public_diagnostic = Precono::Diagnostic.new(
        code: "ACME_PUBLIC", severity: "info", message: "public", source: "acme",
        classification: "public"
      )
      messages = [public_diagnostic, internal_diagnostic, secret_diagnostic]

      kept = Precono.restrict_for_sink(messages, max_classification: "internal", extensions: extensions)
      expect(kept.map(&:classification)).to eq(%w[public internal])

      collection = Precono::Diagnostics.new(diagnostics: messages)
      restricted = Precono.restrict_for_sink(collection, max_classification: "public",
                                                          extensions: extensions)
      expect(restricted).to be_a(Precono::Diagnostics)
      expect(restricted.diagnostics.map(&:code)).to eq(["ACME_PUBLIC"])
    end

    it "reports whether a sink admits a message" do
      expect(Precono.sink_allows?("internal", internal_diagnostic, extensions: extensions)).to be(true)
      expect(Precono.sink_allows?("internal", secret_diagnostic, extensions: extensions)).to be(false)
    end
  end
end
