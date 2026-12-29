# frozen_string_literal: true

module Precono
  # Recursively freezes strings, arrays and hashes so a value object is
  # immutable and Ractor-shareable.
  module DeepFreeze
    module_function

    def call(value)
      case value
      when Hash
        value.each_with_object({}) { |(key, item), out| out[call(key)] = call(item) }.freeze
      when Array
        value.map { |item| call(item) }.freeze
      when String
        value.frozen? ? value : value.dup.freeze
      else
        value.frozen? ? value : value.freeze
      end
    end
  end
end
