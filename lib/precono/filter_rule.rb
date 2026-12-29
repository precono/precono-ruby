# frozen_string_literal: true

module Precono
  # One parsed filter rule: selector=level.
  class FilterRule < Data.define(:selector, :level)
    def initialize(selector:, level:)
      super(
        selector: selector.is_a?(Selector) ? selector : Selector.parse(selector),
        level: level.to_s.freeze
      )
    end
  end
end
