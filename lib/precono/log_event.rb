# frozen_string_literal: true

module Precono
  # A telemetry event emitted on a Precono channel.
  class LogEvent < Data.define(
    :schema_version, :timestamp, :channel, :level, :message, :attributes,
    :correlation_id, :classification, :jsonld_context, :jsonld_type, :jsonld_id, :unmapped
  )
    KNOWN_KEYS = %w[
      schema_version timestamp channel level message attributes
      correlation_id classification @context @type @id unmapped
    ].freeze

    def initialize(
      schema_version: Precono::SCHEMA_VERSION,
      timestamp:, channel:, level:,
      message: nil, attributes: nil, correlation_id: nil, classification: nil,
      jsonld_context: nil, jsonld_type: nil, jsonld_id: nil, unmapped: nil
    )
      unknown = unmapped.is_a?(Hash) ? Validator.stringify_keys(unmapped) : {}

      raw = {
        "schema_version" => schema_version,
        "timestamp" => timestamp,
        "channel" => channel,
        "level" => level
      }
      raw["message"] = message unless message.nil?
      raw["attributes"] = attributes unless attributes.nil?
      raw["correlation_id"] = correlation_id unless correlation_id.nil?
      raw["classification"] = classification unless classification.nil?
      raw["@context"] = jsonld_context unless jsonld_context.nil?
      raw["@type"] = jsonld_type unless jsonld_type.nil?
      raw["@id"] = jsonld_id unless jsonld_id.nil?
      raw["unmapped"] = unmapped if !unmapped.nil? && !unmapped.is_a?(Hash)
      unknown.each { |key, value| raw[key] = value unless KNOWN_KEYS.include?(key) }

      violations = Precono.validate("log_event", raw)
      raise ValidationError.new(violations) unless violations.empty?

      super(
        schema_version: DeepFreeze.call(schema_version.to_s),
        timestamp: DeepFreeze.call(timestamp),
        channel: DeepFreeze.call(channel),
        level: DeepFreeze.call(level),
        message: DeepFreeze.call(message),
        attributes: DeepFreeze.call(attributes),
        correlation_id: DeepFreeze.call(correlation_id),
        classification: DeepFreeze.call(classification),
        jsonld_context: DeepFreeze.call(jsonld_context),
        jsonld_type: DeepFreeze.call(jsonld_type),
        jsonld_id: DeepFreeze.call(jsonld_id),
        unmapped: DeepFreeze.call(unknown)
      )
    end

    def self.from_hash(hash)
      input = Validator.stringify_keys(hash)
      violations = Precono.validate("log_event", input)
      raise ValidationError.new(violations) unless violations.empty?

      unmapped = {}
      input.each { |key, value| unmapped[key] = value unless KNOWN_KEYS.include?(key) }
      input["unmapped"].each { |key, value| unmapped[key] = value } if input["unmapped"].is_a?(Hash)

      new(
        schema_version: input.fetch("schema_version", Precono::SCHEMA_VERSION),
        timestamp: input["timestamp"],
        channel: input["channel"],
        level: input["level"],
        message: input["message"],
        attributes: input["attributes"],
        correlation_id: input["correlation_id"],
        classification: input["classification"],
        jsonld_context: input["@context"],
        jsonld_type: input["@type"],
        jsonld_id: input["@id"],
        unmapped: unmapped
      )
    end

    def self.from_json(json)
      parsed = JSON.parse(json)
      raise ValidationError.new([Violation.new(pointer: "", keyword: "type")]) unless parsed.is_a?(Hash)

      from_hash(parsed)
    end

    # Serialize a LogEvent or an array of LogEvent / hashes as
    # newline-delimited JSON: one canonical JSON event per line.
    def self.to_jsonl(events)
      list = events.is_a?(Array) ? events : [events]
      Jsonl.encode(list.map { |event| event.is_a?(LogEvent) ? event : from_hash(event) })
    end

    # Parse newline-delimited log events. Blank lines are ignored; each line
    # is parsed with LogEvent.from_json semantics.
    def self.from_jsonl(jsonl)
      Jsonl.decode(jsonl) { |line| from_json(line) }
    end

    def to_h
      out = {
        "schema_version" => schema_version,
        "timestamp" => timestamp,
        "channel" => channel,
        "level" => level
      }
      out["message"] = message unless message.nil?
      out["attributes"] = attributes unless attributes.nil?
      out["correlation_id"] = correlation_id unless correlation_id.nil?
      out["classification"] = classification unless classification.nil?
      out["@context"] = jsonld_context unless jsonld_context.nil?
      out["@type"] = jsonld_type unless jsonld_type.nil?
      out["@id"] = jsonld_id unless jsonld_id.nil?
      unmapped.each { |key, value| out[key] = value unless KNOWN_KEYS.include?(key) }
      out
    end

    def to_json(*_args)
      JSON.generate(to_h)
    end
  end
end
