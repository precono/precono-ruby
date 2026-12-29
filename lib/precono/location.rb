# frozen_string_literal: true

module Precono
  # An abstract, platform-neutral locator for a diagnostic or event: artifact
  # URI reference, range of positions, pointer with pointer_scheme, symbol,
  # context snippet, and namespaced extension attributes. At least one locating
  # facet must be present.
  class Location < Data.define(
    :artifact, :range, :pointer, :pointer_scheme, :symbol, :context,
    :jsonld_context, :jsonld_type, :jsonld_id, :unmapped
  )
    KNOWN_KEYS = %w[
      artifact range pointer pointer_scheme symbol context
      @context @type @id unmapped
    ].freeze

    def initialize(
      artifact: nil, range: nil, pointer: nil, pointer_scheme: nil, symbol: nil, context: nil,
      jsonld_context: nil, jsonld_type: nil, jsonld_id: nil, unmapped: nil
    )
      range_value = normalize_range(range)
      unknown = unmapped.is_a?(Hash) ? Validator.stringify_keys(unmapped) : {}

      raw = {}
      raw["artifact"] = artifact unless artifact.nil?
      raw["range"] = range_value.is_a?(Range) ? range_value.to_h : range unless range.nil?
      raw["pointer"] = pointer unless pointer.nil?
      raw["pointer_scheme"] = pointer_scheme unless pointer_scheme.nil?
      raw["symbol"] = symbol unless symbol.nil?
      raw["context"] = context unless context.nil?
      raw["@context"] = jsonld_context unless jsonld_context.nil?
      raw["@type"] = jsonld_type unless jsonld_type.nil?
      raw["@id"] = jsonld_id unless jsonld_id.nil?
      unknown.each { |key, value| raw[key] = value unless KNOWN_KEYS.include?(key) }

      violations = Precono.validate("location", raw)
      raise ValidationError.new(violations) unless violations.empty?

      super(
        artifact: DeepFreeze.call(artifact),
        range: range_value,
        pointer: DeepFreeze.call(pointer),
        pointer_scheme: DeepFreeze.call(pointer_scheme),
        symbol: DeepFreeze.call(symbol),
        context: DeepFreeze.call(context),
        jsonld_context: DeepFreeze.call(jsonld_context),
        jsonld_type: DeepFreeze.call(jsonld_type),
        jsonld_id: DeepFreeze.call(jsonld_id),
        unmapped: DeepFreeze.call(unknown)
      )
    end

    def self.from_hash(hash)
      input = Validator.stringify_keys(hash)
      violations = Precono.validate("location", input)
      raise ValidationError.new(violations) unless violations.empty?

      range = input.key?("range") ? Range.from_hash(input["range"]) : nil
      unmapped = {}
      input.each do |key, value|
        unmapped[key] = value unless KNOWN_KEYS.include?(key)
      end
      input["unmapped"].each { |key, value| unmapped[key] = value } if input["unmapped"].is_a?(Hash)

      new(
        artifact: input["artifact"],
        range: range,
        pointer: input["pointer"],
        pointer_scheme: input["pointer_scheme"],
        symbol: input["symbol"],
        context: input["context"],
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
      out = {}
      out["artifact"] = artifact unless artifact.nil?
      out["range"] = range.to_h if range
      out["pointer"] = pointer unless pointer.nil?
      out["pointer_scheme"] = pointer_scheme unless pointer_scheme.nil?
      out["symbol"] = symbol unless symbol.nil?
      out["context"] = context unless context.nil?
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

    def normalize_range(value)
      case value
      when nil, Range then value
      when Hash then Range.from_hash(value)
      else value
      end
    end
  end
end
