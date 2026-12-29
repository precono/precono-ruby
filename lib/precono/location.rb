# frozen_string_literal: true

module Precono
  # Where a diagnostic applies within a document or input.
  class Location < Data.define(:document, :element_id, :line, :column, :span)
    def initialize(document: nil, element_id: nil, line: nil, column: nil, span: nil)
      span_value = normalize_span(span)
      raw = {}
      raw["document"] = document unless document.nil?
      raw["element_id"] = element_id unless element_id.nil?
      raw["line"] = line unless line.nil?
      raw["column"] = column unless column.nil?
      raw["span"] = span_value.is_a?(Span) ? span_value.to_h : span unless span.nil?

      violations = Precono.validate("location", raw)
      raise ValidationError.new(violations) unless violations.empty?

      super(
        document: DeepFreeze.call(document),
        element_id: DeepFreeze.call(element_id),
        line: line,
        column: column,
        span: span_value
      )
    end

    def self.from_hash(hash)
      input = Validator.stringify_keys(hash)
      violations = Precono.validate("location", input)
      raise ValidationError.new(violations) unless violations.empty?

      span = if input.key?("span")
               Span.new(**{ :start => input["span"]["start"], :end => input["span"]["end"] })
             end
      new(
        document: input["document"],
        element_id: input["element_id"],
        line: input["line"],
        column: input["column"],
        span: span
      )
    end

    def self.from_json(json)
      parsed = JSON.parse(json)
      raise ValidationError.new([Violation.new(pointer: "", keyword: "type")]) unless parsed.is_a?(Hash)

      from_hash(parsed)
    end

    def to_h
      out = {}
      out["document"] = document unless document.nil?
      out["element_id"] = element_id unless element_id.nil?
      out["line"] = line unless line.nil?
      out["column"] = column unless column.nil?
      out["span"] = span.to_h if span
      out
    end

    private

    def normalize_span(span)
      return span if span.nil? || span.is_a?(Span)
      return span unless span.is_a?(Hash)

      hash = Validator.stringify_keys(span)
      Span.new(**{ :start => hash["start"], :end => hash["end"] })
    end
  end
end
