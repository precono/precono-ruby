# frozen_string_literal: true

module Precono
  # Raised when a Diagnostic / Location / Channel / LogEvent / Diagnostics
  # fails validation. Carries the full list of violations.
  class ValidationError < StandardError
    attr_reader :violations

    def initialize(violations)
      @violations = Array(violations).freeze
      summary = @violations.map do |violation|
        pointer = violation.pointer.empty? ? "/" : violation.pointer
        "#{pointer} [#{violation.keyword}]"
      end.join(", ")
      super("Precono validation failed: #{summary}")
    end
  end
end
