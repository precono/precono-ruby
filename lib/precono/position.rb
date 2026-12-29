# frozen_string_literal: true

module Precono
  # A point in the artifact's text: a 0-based Unicode scalar-value offset, or
  # 1-based line and column. At least one coordinate must be present.
  class Position < Data.define(:offset, :line, :column, :unmapped)
    KNOWN_KEYS = %w[offset line column].freeze

    def initialize(offset: nil, line: nil, column: nil, unmapped: nil)
      unknown = unmapped.is_a?(Hash) ? Validator.stringify_keys(unmapped) : {}
      raw = {}
      raw["offset"] = offset unless offset.nil?
      raw["line"] = line unless line.nil?
      raw["column"] = column unless column.nil?
      unknown.each { |key, value| raw[key] = value unless KNOWN_KEYS.include?(key) }

      violations = self.class.validate_position(raw)
      raise ValidationError.new(violations) unless violations.empty?

      super(
        offset: offset,
        line: line,
        column: column,
        unmapped: DeepFreeze.call(unknown)
      )
    end

    def self.from_hash(hash)
      input = Validator.stringify_keys(hash)
      violations = validate_position(input)
      raise ValidationError.new(violations) unless violations.empty?

      unknown = input.reject { |key, _| KNOWN_KEYS.include?(key) }
      new(offset: input["offset"], line: input["line"], column: input["column"], unmapped: unknown)
    end

    # Validate a raw position hash through the Location schema's position
    # definition and re-base the violation pointers onto the position itself.
    def self.validate_position(raw)
      probe = { "range" => { "start" => raw, "end" => { "offset" => 0 } } }
      Precono.validate("location", probe).map do |violation|
        pointer = violation.pointer.delete_prefix("/range/start")
        Violation.new(pointer: pointer, keyword: violation.keyword, message: violation.message)
      end
    end

    def to_h
      out = {}
      out["offset"] = offset unless offset.nil?
      out["line"] = line unless line.nil?
      out["column"] = column unless column.nil?
      unmapped.each { |key, value| out[key] = value unless KNOWN_KEYS.include?(key) }
      out
    end
  end
end
