# frozen_string_literal: true

module Precono
  # A half-open range between two positions in the artifact's text: start is
  # inclusive, end is exclusive.
  class Range < Data.define(:start, :end, :unmapped)
    KNOWN_KEYS = %w[start end].freeze

    def initialize(start:, **rest)
      finish = rest.fetch(:end)
      unmapped = rest[:unmapped]
      unknown = unmapped.is_a?(Hash) ? Validator.stringify_keys(unmapped) : {}
      start_value = normalize_position(start)
      end_value = normalize_position(finish)

      raw = { "start" => start_value.is_a?(Position) ? start_value.to_h : start,
              "end" => end_value.is_a?(Position) ? end_value.to_h : finish }
      unknown.each { |key, value| raw[key] = value unless KNOWN_KEYS.include?(key) }

      violations = self.class.validate_range(raw)
      raise ValidationError.new(violations) unless violations.empty?

      super(
        start: start_value.is_a?(Position) ? start_value : Position.from_hash(start_value),
        end: end_value.is_a?(Position) ? end_value : Position.from_hash(end_value),
        unmapped: DeepFreeze.call(unknown)
      )
    end

    def self.from_hash(hash)
      input = Validator.stringify_keys(hash)
      violations = validate_range(input)
      raise ValidationError.new(violations) unless violations.empty?

      unknown = input.reject { |key, _| KNOWN_KEYS.include?(key) }
      new(
        start: Position.from_hash(input["start"]),
        **{ :end => Position.from_hash(input["end"]), :unmapped => unknown }
      )
    end

    # Validate a raw range hash through the Location schema and re-base the
    # violation pointers onto the range itself.
    def self.validate_range(raw)
      Precono.validate("location", { "range" => raw }).map do |violation|
        pointer = violation.pointer.delete_prefix("/range")
        Violation.new(pointer: pointer, keyword: violation.keyword, message: violation.message)
      end
    end

    def to_h
      out = { "start" => start.to_h, "end" => self.end.to_h }
      unmapped.each { |key, value| out[key] = value unless KNOWN_KEYS.include?(key) }
      out
    end

    private

    def normalize_position(value)
      case value
      when nil, Position then value
      when Hash then Position.from_hash(value)
      else value
      end
    end
  end
end
