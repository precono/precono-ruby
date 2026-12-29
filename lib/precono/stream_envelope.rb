# frozen_string_literal: true

module Precono
  # One record of a Precono JSONL stream: stream position, process and
  # correlation metadata around a message (Diagnostic, Channel, LogEvent or
  # Diagnostics). Parsing materialises the schema_version default and parses
  # +message+ into its model type.
  class StreamEnvelope < Data.define(
    :schema_version, :seq, :timestamp, :correlation_id, :process, :message,
    :jsonld_context, :jsonld_type, :jsonld_id, :unmapped
  )
    KNOWN_KEYS = %w[
      schema_version seq timestamp correlation_id process message
      @context @type @id unmapped
    ].freeze

    def initialize(
      schema_version: Precono::SCHEMA_VERSION,
      message:, seq: nil, timestamp: nil, correlation_id: nil, process: nil,
      jsonld_context: nil, jsonld_type: nil, jsonld_id: nil, unmapped: nil
    )
      unknown = unmapped.is_a?(Hash) ? Validator.stringify_keys(unmapped) : {}

      raw = { "schema_version" => schema_version }
      raw["seq"] = seq unless seq.nil?
      raw["timestamp"] = timestamp unless timestamp.nil?
      raw["correlation_id"] = correlation_id unless correlation_id.nil?
      raw["process"] = process unless process.nil?
      raw["message"] = if message.respond_to?(:to_h) && !message.is_a?(Hash)
                         message.to_h
                       else
                         message
                       end
      raw["@context"] = jsonld_context unless jsonld_context.nil?
      raw["@type"] = jsonld_type unless jsonld_type.nil?
      raw["@id"] = jsonld_id unless jsonld_id.nil?
      raw["unmapped"] = unmapped if !unmapped.nil? && !unmapped.is_a?(Hash)
      unknown.each { |key, value| raw[key] = value unless KNOWN_KEYS.include?(key) }

      violations = Precono.validate("stream_envelope", raw)
      raise ValidationError.new(violations) unless violations.empty?

      parsed_message = normalize_message(message)

      super(
        schema_version: DeepFreeze.call(schema_version.to_s),
        seq: seq,
        timestamp: DeepFreeze.call(timestamp),
        correlation_id: DeepFreeze.call(correlation_id),
        process: DeepFreeze.call(process),
        message: parsed_message,
        jsonld_context: DeepFreeze.call(jsonld_context),
        jsonld_type: DeepFreeze.call(jsonld_type),
        jsonld_id: DeepFreeze.call(jsonld_id),
        unmapped: DeepFreeze.call(unknown)
      )
    end

    def self.from_hash(hash)
      input = Validator.stringify_keys(hash)
      violations = Precono.validate("stream_envelope", input)
      raise ValidationError.new(violations) unless violations.empty?

      unmapped = {}
      input.each { |key, value| unmapped[key] = value unless KNOWN_KEYS.include?(key) }
      input["unmapped"].each { |key, value| unmapped[key] = value } if input["unmapped"].is_a?(Hash)

      new(
        schema_version: input.fetch("schema_version", Precono::SCHEMA_VERSION),
        seq: input["seq"],
        timestamp: input["timestamp"],
        correlation_id: input["correlation_id"],
        process: input["process"],
        message: input["message"],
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

    def to_h
      out = { "schema_version" => schema_version }
      out["seq"] = seq unless seq.nil?
      out["timestamp"] = timestamp unless timestamp.nil?
      out["correlation_id"] = correlation_id unless correlation_id.nil?
      out["process"] = process unless process.nil?
      out["message"] = message.respond_to?(:to_h) ? message.to_h : message
      out["@context"] = jsonld_context unless jsonld_context.nil?
      out["@type"] = jsonld_type unless jsonld_type.nil?
      out["@id"] = jsonld_id unless jsonld_id.nil?
      unmapped.each { |key, value| out[key] = value unless KNOWN_KEYS.include?(key) }
      out
    end

    def to_json(*_args)
      JSON.generate(to_h)
    end

    private

    def normalize_message(message)
      case message
      when Diagnostic, Diagnostics, Channel, LogEvent then message
      when Hash
        case Dispatch.message_target(Validator.stringify_keys(message))
        when "diagnostic" then Diagnostic.from_hash(message)
        when "diagnostics" then Diagnostics.from_hash(message)
        when "log_event" then LogEvent.from_hash(message)
        when "channel" then Channel.from_hash(message)
        else message
        end
      else message
      end
    end
  end
end
