# frozen_string_literal: true

module Precono
  # One validation problem: a JSON Pointer into the validated input and the
  # keyword that failed.
  class Violation < Data.define(:pointer, :keyword, :message)
    def initialize(pointer:, keyword:, message: nil)
      super(
        pointer: pointer.to_s.freeze,
        keyword: keyword.to_s.freeze,
        message: message.nil? ? nil : message.to_s.freeze
      )
    end

    def to_h
      out = { "pointer" => pointer, "keyword" => keyword }
      out["message"] = message unless message.nil?
      out
    end
  end
end
