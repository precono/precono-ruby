# frozen_string_literal: true

module Precono
  # A collection of Diagnostic messages exchanged as one payload.
  class Diagnostics < Data.define(
    :schema_version, :diagnostics, :provenance,
    :jsonld_context, :jsonld_type, :jsonld_id, :unmapped
  )
    KNOWN_KEYS = %w[schema_version diagnostics provenance @context @type @id unmapped].freeze

    def initialize(
      schema_version: Precono::SCHEMA_VERSION, diagnostics:, provenance: nil,
      jsonld_context: nil, jsonld_type: nil, jsonld_id: nil, unmapped: nil
    )
      items = normalize_diagnostics(diagnostics)
      unknown = unmapped.is_a?(Hash) ? Validator.stringify_keys(unmapped) : {}

      raw = { "schema_version" => schema_version }
      raw["diagnostics"] = if items.is_a?(Array)
                             items.map { |item| item.is_a?(Diagnostic) ? item.to_h : item }
                           else
                             diagnostics
                           end
      raw["provenance"] = provenance unless provenance.nil?
      raw["@context"] = jsonld_context unless jsonld_context.nil?
      raw["@type"] = jsonld_type unless jsonld_type.nil?
      raw["@id"] = jsonld_id unless jsonld_id.nil?
      raw["unmapped"] = unmapped if !unmapped.nil? && !unmapped.is_a?(Hash)
      unknown.each { |key, value| raw[key] = value unless KNOWN_KEYS.include?(key) }

      violations = Precono.validate("diagnostics", raw)
      raise ValidationError.new(violations) unless violations.empty?

      super(
        schema_version: DeepFreeze.call(schema_version.to_s),
        diagnostics: DeepFreeze.call(items),
        provenance: DeepFreeze.call(provenance),
        jsonld_context: DeepFreeze.call(jsonld_context),
        jsonld_type: DeepFreeze.call(jsonld_type),
        jsonld_id: DeepFreeze.call(jsonld_id),
        unmapped: DeepFreeze.call(unknown)
      )
    end

    def self.from_hash(hash)
      input = Validator.stringify_keys(hash)
      violations = Precono.validate("diagnostics", input)
      raise ValidationError.new(violations) unless violations.empty?

      items = input["diagnostics"].map { |item| Diagnostic.from_hash(item) }
      unmapped = {}
      input.each { |key, value| unmapped[key] = value unless KNOWN_KEYS.include?(key) }
      input["unmapped"].each { |key, value| unmapped[key] = value } if input["unmapped"].is_a?(Hash)

      new(
        schema_version: input.fetch("schema_version", Precono::SCHEMA_VERSION),
        diagnostics: items,
        provenance: input["provenance"],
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

    # Serialize a Diagnostics collection (or an array of Diagnostic / hashes)
    # as newline-delimited JSON: one canonical JSON diagnostic per line.
    def self.to_jsonl(value)
      collection =
        case value
        when Diagnostics then value
        when Diagnostic then new(diagnostics: [value])
        else new(diagnostics: value)
        end
      Jsonl.encode(collection.diagnostics)
    end

    # Parse newline-delimited diagnostics. Blank lines are ignored; each line
    # is parsed with Diagnostic.from_json semantics.
    def self.from_jsonl(jsonl)
      Jsonl.decode(jsonl) { |line| Diagnostic.from_json(line) }
    end

    def to_h
      out = {
        "schema_version" => schema_version,
        "diagnostics" => diagnostics.map(&:to_h)
      }
      out["provenance"] = provenance unless provenance.nil?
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

    def normalize_diagnostics(diagnostics)
      return diagnostics unless diagnostics.is_a?(Array)

      diagnostics.map do |item|
        case item
        when Diagnostic then item
        when Hash then Diagnostic.from_hash(item)
        else item
        end
      end
    end
  end
end
