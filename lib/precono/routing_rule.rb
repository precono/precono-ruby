# frozen_string_literal: true

module Precono
  # One parsed routing rule: selector=>sink.
  class RoutingRule < Data.define(:selector, :sink)
    def initialize(selector:, sink:)
      super(
        selector: selector.is_a?(Selector) ? selector : Selector.parse(selector),
        sink: sink.to_s.freeze
      )
    end
  end
end
