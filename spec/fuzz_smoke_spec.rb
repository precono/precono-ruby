# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe "malformed-input fuzz smoke tests" do
  SEED = 2_026_1230
  ALPHABET = "abcXYZ 0123_-.:/é😀\"\\\n\t\x01"

  def random_string(rng, max_len = 10)
    Array.new(rng.rand(0..max_len)) { ALPHABET[rng.rand(ALPHABET.length)] }.join
  end

  def random_json(rng, depth = 0)
    if depth > 5
      return [nil, true, false, 0, -1, 1.5, 1e21, random_string(rng)].sample(random: rng)
    end

    case rng.rand(0..6)
    when 0
      Array.new(rng.rand(0..4)) { [random_string(rng), random_json(rng, depth + 1)] }.to_h
    when 1
      Array.new(rng.rand(0..4)) { random_json(rng, depth + 1) }
    when 2
      [0, -0.0, 1, -1, 1.5, 1e21, 1e-7, 2**53].sample(random: rng)
    when 3
      [nil, true, false].sample(random: rng)
    else
      random_string(rng)
    end
  end

  let(:targets) do
    %w[diagnostic location channel log_event diagnostics provenance stream_envelope policy]
  end

  it "validate never raises on random JSON" do
    rng = Random.new(SEED)
    150.times do
      value = random_json(rng)
      target = targets.sample(random: rng)
      violations = Precono.validate(target, value)
      expect(violations).to be_an(Array)
      violations.each do |violation|
        expect(violation.pointer).to be_a(String)
        expect(violation.keyword).to be_a(String)
      end
    end
  end

  it "model parsers raise only Precono::ValidationError on random mappings" do
    rng = Random.new(SEED + 1)
    parsers = [Precono::Diagnostic, Precono::Channel, Precono::LogEvent, Precono::Diagnostics]
    150.times do
      value = random_json(rng)
      next unless value.is_a?(Hash)

      parsers.each do |parser|
        parser.from_hash(value)
      rescue Precono::ValidationError
        nil
      end
    end
  end

  it "handles deeply nested input" do
    value = { "diagnostics" => [] }
    node = value
    30.times do
      child = {}
      node["x"] = child
      node = child
    end
    expect(Precono.validate("diagnostics", value)).to be_an(Array)
  end

  it "decode_stream rejects garbage without crashing" do
    rng = Random.new(SEED + 2)
    60.times do
      text = random_string(rng, 30)
      begin
        Precono.decode_stream(text)
      rescue Precono::ValidationError, JSON::ParserError, ArgumentError
        nil
      end
    end
  end

  it "policy parsers raise only Precono::ValidationError on garbage" do
    rng = Random.new(SEED + 3)
    80.times do
      text = random_string(rng, 16)
      %i[parse_filter parse_routing].each do |parser|
        Precono.public_send(parser, text)
      rescue Precono::ValidationError
        nil
      end
      begin
        Precono.parse_policy(random_json(rng))
      rescue Precono::ValidationError
        nil
      end
    end
  end

  it "valid random diagnostics round-trip idempotently" do
    rng = Random.new(SEED + 4)
    50.times do
      document = {
        "code" => "ACME_#{Array.new(6) { 'ABCDEFGHIJKLMNOPQRSTUVWXYZ_'[rng.rand(27)] }.join}",
        "severity" => %w[error warning info hint].sample(random: rng),
        "message" => random_string(rng, 20),
        "source" => "acme"
      }
      parsed = Precono::Diagnostic.from_hash(document)
      serialized = parsed.to_h
      expect(Precono::Diagnostic.from_hash(serialized).to_h).to eq(serialized)
    end
  end
end
