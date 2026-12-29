# frozen_string_literal: true

module Precono
  # A declared logging/telemetry channel: a dot-namespaced name, its minimum
  # emitted level, and the library that owns it.
  class Channel < Data.define(
    :schema_version, :name, :level, :source, :description, :classification,
    :jsonld_context, :jsonld_type, :jsonld_id, :unmapped
  )
    KNOWN_KEYS = %w[
      schema_version name level source description classification @context @type @id unmapped
    ].freeze

    def initialize(
      schema_version: Precono::SCHEMA_VERSION,
      name:, level:, source:, description: nil, classification: nil,
      jsonld_context: nil, jsonld_type: nil, jsonld_id: nil, unmapped: nil
    )
      unknown = unmapped.is_a?(Hash) ? Validator.stringify_keys(unmapped) : {}

      raw = {
        "schema_version" => schema_version,
        "name" => name,
        "level" => level,
        "source" => source
      }
      raw["description"] = description unless description.nil?
      raw["classification"] = classification unless classification.nil?
      raw["@context"] = jsonld_context unless jsonld_context.nil?
      raw["@type"] = jsonld_type unless jsonld_type.nil?
      raw["@id"] = jsonld_id unless jsonld_id.nil?
      raw["unmapped"] = unmapped if !unmapped.nil? && !unmapped.is_a?(Hash)
      unknown.each { |key, value| raw[key] = value unless KNOWN_KEYS.include?(key) }

      violations = Precono.validate("channel", raw)
      raise ValidationError.new(violations) unless violations.empty?

      super(
        schema_version: DeepFreeze.call(schema_version.to_s),
        name: DeepFreeze.call(name),
        level: DeepFreeze.call(level),
        source: DeepFreeze.call(source),
        description: DeepFreeze.call(description),
        classification: DeepFreeze.call(classification),
        jsonld_context: DeepFreeze.call(jsonld_context),
        jsonld_type: DeepFreeze.call(jsonld_type),
        jsonld_id: DeepFreeze.call(jsonld_id),
        unmapped: DeepFreeze.call(unknown)
      )
    end

    def self.from_hash(hash)
      input = Validator.stringify_keys(hash)
      violations = Precono.validate("channel", input)
      raise ValidationError.new(violations) unless violations.empty?

      unmapped = {}
      input.each { |key, value| unmapped[key] = value unless KNOWN_KEYS.include?(key) }
      input["unmapped"].each { |key, value| unmapped[key] = value } if input["unmapped"].is_a?(Hash)

      new(
        schema_version: input.fetch("schema_version", Precono::SCHEMA_VERSION),
        name: input["name"],
        level: input["level"],
        source: input["source"],
        description: input["description"],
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

    def to_h
      out = {
        "schema_version" => schema_version,
        "name" => name,
        "level" => level,
        "source" => source
      }
      out["description"] = description unless description.nil?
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
