# frozen_string_literal: true

require_relative "spec_helper"
require "json"

RSpec.describe "Stream envelopes and helpers" do
  let(:diagnostic_hash) do
    {
      "code" => "ACME_PARSE_ERROR",
      "severity" => "error",
      "message" => "Unexpected token",
      "source" => "acme"
    }
  end

  let(:diagnostic) { Precono::Diagnostic.from_hash(diagnostic_hash) }

  describe Precono::StreamEnvelope do
    it "defaults schema_version and parses the message into its model" do
      envelope = described_class.from_hash(
        "seq" => 2,
        "message" => diagnostic_hash,
        "future_envelope_field" => true
      )
      expect(envelope.schema_version).to eq("0.3.0")
      expect(envelope.message).to be_a(Precono::Diagnostic)
      expect(envelope.message.schema_version).to eq("0.3.0")
      expect(envelope.unmapped).to eq("future_envelope_field" => true)
      expect(envelope.to_h).to eq(
        "schema_version" => "0.3.0",
        "seq" => 2,
        "message" => diagnostic_hash.merge("schema_version" => "0.3.0"),
        "future_envelope_field" => true
      )
      expect(envelope).to be_frozen
      expect(Ractor.shareable?(envelope)).to be(true)
    end

    it "keeps message unknown fields in the message model" do
      envelope = described_class.from_hash(
        "message" => diagnostic_hash.merge("future_field" => true)
      )
      expect(envelope.unmapped).to eq({})
      expect(envelope.message.unmapped).to eq("future_field" => true)
      expect(envelope.to_h["message"]).to include("future_field" => true)
    end

    it "parses LogEvent, Channel and Diagnostics messages" do
      event = { "timestamp" => "2026-12-29T02:00:00Z", "channel" => "acme.compile",
                "level" => "info" }
      channel = { "name" => "acme.compile", "level" => "info", "source" => "acme" }
      diagnostics = { "diagnostics" => [diagnostic_hash] }

      expect(described_class.from_hash("message" => event).message).to be_a(Precono::LogEvent)
      expect(described_class.from_hash("message" => channel).message).to be_a(Precono::Channel)
      expect(described_class.from_hash("message" => diagnostics).message).to be_a(Precono::Diagnostics)
    end

    it "keeps JSON-LD keywords as first-class envelope attributes" do
      envelope = described_class.from_hash(
        "@context" => "https://precono.org/ns/0.3/context.jsonld",
        "@type" => "precono:StreamEnvelope",
        "@id" => "urn:precono:stream:1",
        "message" => diagnostic_hash
      )
      expect(envelope.unmapped).to eq({})
      expect(envelope.to_h["@context"]).to eq("https://precono.org/ns/0.3/context.jsonld")
      expect(envelope.to_h["@type"]).to eq("precono:StreamEnvelope")
      expect(envelope.to_h["@id"]).to eq("urn:precono:stream:1")
    end

    it "rejects invalid envelopes and messages" do
      expect { described_class.from_hash("message" => "not an object") }
        .to raise_error(Precono::ValidationError) do |error|
          expect(error.violations.map { |v| [v.pointer, v.keyword] }).to include(["/message", "type"])
        end
      expect { described_class.from_hash(
        "message" => { "severity" => "error", "message" => "m", "source" => "acme" }
      ) }
        .to raise_error(Precono::ValidationError) do |error|
          expect(error.violations.map { |v| [v.pointer, v.keyword] })
            .to include(["/message/code", "required"])
        end
    end
  end

  describe "encode_stream and decode_stream" do
    it "encodes canonical LF-terminated envelopes and decodes them back" do
      stream = Precono.encode_stream(
        [diagnostic_hash],
        timestamp: "2026-12-29T02:00:00Z",
        correlation_id: "corr-1",
        process: { "pid" => 42 },
        start_seq: 3
      )
      expect(stream).to end_with("\n")
      expect(stream.lines.length).to eq(1)
      line = stream.chomp
      expect(Precono.canonical_json(JSON.parse(line))).to eq(line)

      envelopes = Precono.decode_stream(stream)
      expect(envelopes.length).to eq(1)
      expect(envelopes.first).to be_a(Precono::StreamEnvelope)
      expect(envelopes.first.seq).to eq(3)
      expect(envelopes.first.correlation_id).to eq("corr-1")
      expect(envelopes.first.process).to eq("pid" => 42)
      expect(envelopes.first.message).to eq(diagnostic)
    end

    it "defaults timestamp to the current UTC RFC 3339 time" do
      stream = Precono.encode_stream([diagnostic])
      envelope = Precono.decode_stream(stream).first
      expect(envelope.timestamp).to match(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/)
    end

    it "ignores blank lines and raises on invalid lines" do
      line = Precono.encode_stream([diagnostic], timestamp: "2026-12-29T02:00:00Z")
      expect(Precono.decode_stream("\n#{line}\n  \n").length).to eq(1)
      expect { Precono.decode_stream('{"message":{"foo":"bar"}}') }
        .to raise_error(Precono::ValidationError)
      expect { Precono.decode_stream("{not json}\n") }.to raise_error(JSON::ParserError)
    end
  end

  describe "environment discovery" do
    it "prefers PRECONO_ENDPOINT, then PRECONO_SINK, then jsonl://stdout" do
      expect(Precono.sink_from_env("PRECONO_ENDPOINT" => "unix:///tmp/p.sock",
                                   "PRECONO_SINK" => "jsonl://x")).to eq("unix:///tmp/p.sock")
      expect(Precono.sink_from_env("PRECONO_ENDPOINT" => "", "PRECONO_SINK" => "text://stderr"))
        .to eq("text://stderr")
      expect(Precono.sink_from_env({})).to eq("jsonl://stdout")
    end

    it "resolves correlation ids from PRECONO_CORRELATION_ID or TRACEPARENT" do
      expect(Precono.correlation_id_from_env("PRECONO_CORRELATION_ID" => "cid-1")).to eq("cid-1")
      expect(Precono.correlation_id_from_env(
               "TRACEPARENT" => "00-4bf92f3577b34da6a3ce929d0e0e4736-00f067aa0ba902b7-01"
             )).to eq("4bf92f3577b34da6a3ce929d0e0e4736")
      expect(Precono.correlation_id_from_env("TRACEPARENT" => "bad")).to be_nil
      expect(Precono.correlation_id_from_env({})).to be_nil
    end
  end
end
