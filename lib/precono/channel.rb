# frozen_string_literal: true

module Precono
  # A declared logging/telemetry channel: a dot-namespaced name, its minimum
  # emitted level, and the library that owns it.
  class Channel < Data.define(:schema_version, :name, :level, :source, :description, :unmapped)
    KNOWN_KEYS = %w[schema_version name level source description unmapped].freeze

    def initialize(
      schema_version: Precono::SCHEMA_VERSION,
      name:, level:, source:, description: nil, unmapped: nil
    )
      unknown = unmapped.is_a?(Hash) ? Validator.stringify_keys(unmapped) : {}

      raw = {
        "schema_version" => schema_version,
        "name" => name,
        "level" => level,
        "source" => source
      }
      raw["description"] = description unless description.nil?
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
      unmapped.each { |key, value| out[key] = value unless KNOWN_KEYS.include?(key) }
      out
    end

    def to_json(*_args)
      JSON.generate(to_h)
    end
  end
end
