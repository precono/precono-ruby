# frozen_string_literal: true

require_relative "spec_helper"
require "json"

RSpec.describe "JSONL stream helpers" do
  let(:diagnostic_one) do
    Precono::Diagnostic.new(
      code: "ACME_PARSE_ERROR",
      severity: "error",
      message: "Unexpected token at line 1",
      source: "acme"
    )
  end

  let(:diagnostic_two) do
    Precono::Diagnostic.new(
      code: "ACME_ITEM_NOT_FOUND",
      severity: "warning",
      message: "Item not found.",
      source: "acme"
    )
  end

  let(:event_one) do
    Precono::LogEvent.new(
      timestamp: "2026-12-29T02:00:00Z",
      channel: "acme.parse",
      level: "info",
      message: "Parsing started",
      attributes: { "duration_ms" => 1200 }
    )
  end

  let(:event_two) do
    Precono::LogEvent.new(
      timestamp: "2026-12-29T02:00:01Z",
      channel: "acme.parse",
      level: "warn",
      message: "Parsing slow"
    )
  end

  describe "Precono::Diagnostics" do
    subject(:klass) { Precono::Diagnostics }

    it "emits one canonical JSON diagnostic per line" do
      jsonl = klass.to_jsonl([diagnostic_one, diagnostic_two])
      lines = jsonl.lines

      expect(lines.length).to eq(2)
      expect(lines).to all(end_with("\n"))
      expect(lines[0]).to eq("#{Precono.canonical_json(diagnostic_one.to_h)}\n")
      expect(lines[1]).to eq("#{Precono.canonical_json(diagnostic_two.to_h)}\n")
    end

    it "canonicalizes each line (sorted keys, schema_version present)" do
      line = klass.to_jsonl([diagnostic_one]).chomp

      expect(line).to start_with('{"code":"ACME_PARSE_ERROR"')
      expect(line).to include('"schema_version":"0.2.0"')
      expect(Precono.canonical_json(JSON.parse(line))).to eq(line)
    end

    it "accepts a Diagnostics collection or an array of hashes" do
      collection = klass.from_hash({ "diagnostics" => [diagnostic_one.to_h] })
      expected = klass.to_jsonl([diagnostic_one])

      expect(klass.to_jsonl(collection)).to eq(expected)
      expect(klass.to_jsonl([diagnostic_one.to_h])).to eq(expected)
      expect(klass.to_jsonl(diagnostic_one)).to eq(expected)
    end

    it "emits an empty string for an empty collection" do
      expect(klass.to_jsonl([])).to eq("")
    end

    it "round-trips diagnostics through from_jsonl" do
      jsonl = klass.to_jsonl([diagnostic_one, diagnostic_two])
      expect(klass.from_jsonl(jsonl)).to eq([diagnostic_one, diagnostic_two])
    end

    it "ignores blank lines and accepts input without a trailing newline" do
      stream = "\n  \n#{diagnostic_one.to_json}\n\t\n#{diagnostic_two.to_json}"
      expect(klass.from_jsonl(stream)).to eq([diagnostic_one, diagnostic_two])
      expect(klass.from_jsonl("")).to eq([])
      expect(klass.from_jsonl("\n \n")).to eq([])
    end

    it "applies from_json semantics to each line (schema_version default, unmapped)" do
      raw = '{"code":"ACME_PARSE_ERROR","severity":"error","message":"m","source":"acme","future_flag":true}'
      parsed = klass.from_jsonl(raw).first

      expect(parsed.schema_version).to eq("0.2.0")
      expect(parsed.unmapped).to eq("future_flag" => true)
      expect(JSON.parse(klass.to_jsonl([parsed]).chomp))
        .to eq(JSON.parse(raw).merge("schema_version" => "0.2.0"))
    end

    it "raises ValidationError for an invalid line" do
      expect { klass.from_jsonl('{"code":"ACME_PARSE_ERROR"}') }
        .to raise_error(Precono::ValidationError)
    end

    it "raises JSON::ParserError for a malformed line" do
      expect { klass.from_jsonl("{not json}\n") }.to raise_error(JSON::ParserError)
    end
  end

  describe "Precono::LogEvent" do
    subject(:klass) { Precono::LogEvent }

    it "emits one canonical JSON event per line" do
      jsonl = klass.to_jsonl([event_one, event_two])
      lines = jsonl.lines

      expect(lines.length).to eq(2)
      expect(lines[0]).to eq("#{Precono.canonical_json(event_one.to_h)}\n")
      expect(lines[1]).to eq("#{Precono.canonical_json(event_two.to_h)}\n")
    end

    it "accepts a single event, an array, or hashes" do
      expected = klass.to_jsonl([event_one])

      expect(klass.to_jsonl(event_one)).to eq(expected)
      expect(klass.to_jsonl([event_one.to_h])).to eq(expected)
    end

    it "round-trips events through from_jsonl" do
      jsonl = klass.to_jsonl([event_one, event_two])
      expect(klass.from_jsonl(jsonl)).to eq([event_one, event_two])
    end

    it "ignores blank lines and applies from_json semantics" do
      raw = '{"timestamp":"2026-12-29T02:00:00Z","channel":"acme.parse","level":"info","extra":1}'
      parsed = klass.from_jsonl("\n#{raw}\n \n").first

      expect(parsed.schema_version).to eq("0.2.0")
      expect(parsed.unmapped).to eq("extra" => 1)
      expect(klass.from_jsonl("")).to eq([])
    end

    it "raises ValidationError for an invalid line" do
      expect { klass.from_jsonl('{"channel":"acme.parse"}') }
        .to raise_error(Precono::ValidationError)
    end
  end
end
