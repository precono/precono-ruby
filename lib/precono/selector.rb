# frozen_string_literal: true

module Precono
  # A policy selector: dot-separated segments, each `*` or a literal matching
  # [A-Za-z_][A-Za-z0-9_]*. Matches a dot-separated name when the selector has
  # no more segments than the name and each segment is `*` or equals the name
  # segment at that position.
  class Selector < Data.define(:segments)
    LITERAL = /[A-Za-z_][A-Za-z0-9_]*/
    GRAMMAR = /\A(?:\*|#{LITERAL})(?:\.(?:\*|#{LITERAL}))*\z/

    def self.parse(expression)
      unless expression.is_a?(String) && GRAMMAR.match?(expression)
        raise ArgumentError, "invalid policy selector: #{expression.inspect}"
      end

      new(segments: expression.split("."))
    end

    def self.valid?(expression)
      expression.is_a?(String) && GRAMMAR.match?(expression)
    end

    def initialize(segments:)
      super(segments: DeepFreeze.call(Array(segments).map(&:to_s)))
    end

    def segment_count
      segments.length
    end

    def match_name?(name)
      return false if name.nil?

      parts = name.to_s.split(".")
      return false if segments.length > parts.length

      segments.each_with_index.all? do |segment, index|
        segment == "*" || segment == parts[index]
      end
    end

    def match_any?(names)
      Array(names).any? { |name| match_name?(name) }
    end

    def to_s
      segments.join(".")
    end
  end
end
