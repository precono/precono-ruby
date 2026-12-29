# frozen_string_literal: true

module Precono
  # Half-open character offset range [start, end) within a document's text.
  class Span < Data.define(:start, :end)
    def initialize(start:, **rest)
      finish = rest.fetch(:end)
      violations = Precono.validate("location", { "span" => { "start" => start, "end" => finish } })
      raise ValidationError.new(violations) unless violations.empty?

      super(**{ :start => start, :end => finish })
    end

    def to_h
      { "start" => start, "end" => self.end }
    end
  end
end
