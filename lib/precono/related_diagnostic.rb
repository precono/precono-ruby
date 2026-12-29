# frozen_string_literal: true

module Precono
  # A diagnostic related to another diagnostic: code, optional message and
  # location, plus preserved unknown fields.
  class RelatedDiagnostic < Data.define(:code, :message, :location, :unmapped)
    KNOWN_KEYS = %w[code message location].freeze

    def initialize(code:, message: nil, location: nil, unmapped: nil)
      loc = normalize_location(location)
      unknown = normalized_unmapped(unmapped)

      raw = { "code" => code }
      raw["message"] = message unless message.nil?
      raw["location"] = loc.is_a?(Location) ? loc.to_h : location unless location.nil?
      unknown.each { |key, value| raw[key] = value unless KNOWN_KEYS.include?(key) }

      violations = validate_related_item(raw)
      raise ValidationError.new(violations) unless violations.empty?

      super(
        code: DeepFreeze.call(code),
        message: DeepFreeze.call(message),
        location: loc,
        unmapped: DeepFreeze.call(unknown)
      )
    end

    def self.from_hash(hash)
      input = Validator.stringify_keys(hash)
      location = input["location"].is_a?(Hash) ? Location.from_hash(input["location"]) : input["location"]
      unmapped = input.reject { |key, _| KNOWN_KEYS.include?(key) }
      new(code: input["code"], message: input["message"], location: location, unmapped: unmapped)
    end

    def to_h
      out = { "code" => code }
      out["message"] = message unless message.nil?
      out["location"] = location.to_h if location
      unmapped.each { |key, value| out[key] = value unless KNOWN_KEYS.include?(key) }
      out
    end

    private

    def normalize_location(location)
      case location
      when nil, Location then location
      when Hash then Location.from_hash(location)
      else location
      end
    end

    def normalized_unmapped(unmapped)
      return {} if unmapped.nil?
      unless unmapped.is_a?(Hash)
        raise ValidationError.new([Violation.new(pointer: "/unmapped", keyword: "type")])
      end

      Validator.stringify_keys(unmapped)
    end

    # Validate the related-diagnostic object by embedding it in a minimal
    # Diagnostic, then re-base the violation pointers onto the item.
    def validate_related_item(raw)
      probe = {
        "code" => "PRECONO_RELATED_CHECK",
        "severity" => "error",
        "message" => "related diagnostic validation probe",
        "source" => "precono",
        "related" => [raw]
      }
      Precono.validate("diagnostic", probe).map do |violation|
        Violation.new(
          pointer: violation.pointer.delete_prefix("/related/0"),
          keyword: violation.keyword,
          message: violation.message
        )
      end
    end
  end
end
