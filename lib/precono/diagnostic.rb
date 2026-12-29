# frozen_string_literal: true

module Precono
  # A diagnostic message (error, warning, info or hint) emitted as API data.
  #
  # Instances are frozen and Ractor-shareable: all nested values are deeply
  # frozen on construction. Unknown top-level fields are preserved in
  # +unmapped+ and written back at the top level on serialization.
  class Diagnostic < Data.define(
    :schema_version, :code, :severity, :message, :source,
    :status, :classification, :location, :notes, :related, :fix,
    :correlation_id, :metadata,
    :jsonld_context, :jsonld_type, :jsonld_id, :unmapped
  )
    KNOWN_KEYS = %w[
      schema_version code severity message source status classification
      location notes related fix correlation_id metadata @context @type @id unmapped
    ].freeze

    def initialize(
      schema_version: Precono::SCHEMA_VERSION,
      code:, severity:, message:, source:,
      status: nil, classification: nil, location: nil, notes: nil, related: nil, fix: nil,
      correlation_id: nil, metadata: nil,
      jsonld_context: nil, jsonld_type: nil, jsonld_id: nil, unmapped: nil
    )
      loc = normalize_location(location)
      rel = normalize_related(related)
      unknown = unmapped.is_a?(Hash) ? Validator.stringify_keys(unmapped) : {}

      raw = {
        "schema_version" => schema_version,
        "code" => code,
        "severity" => severity,
        "message" => message,
        "source" => source
      }
      raw["status"] = status unless status.nil?
      raw["classification"] = classification unless classification.nil?
      raw["location"] = loc.is_a?(Location) ? loc.to_h : location unless location.nil?
      raw["notes"] = notes unless notes.nil?
      if !related.nil?
        raw["related"] = rel.is_a?(Array) ? rel.map { |item| item.is_a?(RelatedDiagnostic) ? item.to_h : item } : related
      end
      raw["fix"] = fix unless fix.nil?
      raw["correlation_id"] = correlation_id unless correlation_id.nil?
      raw["metadata"] = metadata unless metadata.nil?
      raw["@context"] = jsonld_context unless jsonld_context.nil?
      raw["@type"] = jsonld_type unless jsonld_type.nil?
      raw["@id"] = jsonld_id unless jsonld_id.nil?
      raw["unmapped"] = unmapped if !unmapped.nil? && !unmapped.is_a?(Hash)
      unknown.each { |key, value| raw[key] = value unless KNOWN_KEYS.include?(key) }

      violations = Precono.validate("diagnostic", raw)
      raise ValidationError.new(violations) unless violations.empty?

      super(
        schema_version: DeepFreeze.call(schema_version.to_s),
        code: DeepFreeze.call(code),
        severity: DeepFreeze.call(severity),
        message: DeepFreeze.call(message),
        source: DeepFreeze.call(source),
        status: DeepFreeze.call(status),
        classification: DeepFreeze.call(classification),
        location: loc,
        notes: DeepFreeze.call(notes),
        related: DeepFreeze.call(rel),
        fix: DeepFreeze.call(fix),
        correlation_id: DeepFreeze.call(correlation_id),
        metadata: DeepFreeze.call(metadata),
        jsonld_context: DeepFreeze.call(jsonld_context),
        jsonld_type: DeepFreeze.call(jsonld_type),
        jsonld_id: DeepFreeze.call(jsonld_id),
        unmapped: DeepFreeze.call(unknown)
      )
    end

    def self.from_hash(hash)
      input = Validator.stringify_keys(hash)
      violations = Precono.validate("diagnostic", input)
      raise ValidationError.new(violations) unless violations.empty?

      location = input.key?("location") ? Location.from_hash(input["location"]) : nil
      related = input.key?("related") ? input["related"].map { |item| RelatedDiagnostic.from_hash(item) } : nil
      unmapped = {}
      input.each do |key, value|
        unmapped[key] = value unless KNOWN_KEYS.include?(key)
      end
      input["unmapped"].each { |key, value| unmapped[key] = value } if input["unmapped"].is_a?(Hash)

      new(
        schema_version: input.fetch("schema_version", Precono::SCHEMA_VERSION),
        code: input["code"],
        severity: input["severity"],
        message: input["message"],
        source: input["source"],
        status: input["status"],
        classification: input["classification"],
        location: location,
        notes: input["notes"],
        related: related,
        fix: input["fix"],
        correlation_id: input["correlation_id"],
        metadata: input["metadata"],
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
        "code" => code,
        "severity" => severity,
        "message" => message,
        "source" => source
      }
      out["status"] = status unless status.nil?
      out["classification"] = classification unless classification.nil?
      out["location"] = location.to_h if location
      out["notes"] = notes unless notes.nil?
      out["related"] = related.map(&:to_h) unless related.nil?
      out["fix"] = fix unless fix.nil?
      out["correlation_id"] = correlation_id unless correlation_id.nil?
      out["metadata"] = metadata unless metadata.nil?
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

    def normalize_location(location)
      case location
      when nil, Location then location
      when Hash then Location.from_hash(location)
      else location
      end
    end

    def normalize_related(related)
      return nil if related.nil?
      return related unless related.is_a?(Array)

      related.map do |item|
        case item
        when RelatedDiagnostic then item
        when Hash then RelatedDiagnostic.from_hash(item)
        else item
        end
      end
    end
  end
end
