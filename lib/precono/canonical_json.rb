# frozen_string_literal: true

require "json"

module Precono
  # RFC 8785 JSON Canonicalization Scheme (JCS): deterministic JSON for hashing
  # and signing. Object keys are sorted by UTF-16 code units, numbers use
  # ECMAScript formatting, strings use minimal JSON escaping.
  module CanonicalJson
    ESCAPES = {
      "\b" => "\\b", "\f" => "\\f", "\n" => "\\n", "\r" => "\\r", "\t" => "\\t",
      '"' => '\"', "\\" => "\\\\"
    }.freeze

    module_function

    def call(value)
      if Precono::Native::LOADED
        begin
          payload = JSON.generate(value)
        rescue JSON::JSONError, TypeError, ArgumentError
          payload = nil
        end
        if payload
          begin
            return Precono::Native.canonical_json(payload)
          rescue ArgumentError
            # Fall back to the pure-Ruby JCS implementation.
          end
        end
      end
      case value
      when Hash then object(value)
      when Array then "[#{value.map { |item| call(item) }.join(',')}]"
      when String, Symbol then string(value.to_s)
      when Integer then number(value.to_f)
      when Float then number(value)
      when true then "true"
      when false then "false"
      when nil then "null"
      else
        raise ArgumentError, "invalid JSON value: #{value.class}"
      end
    end

    def object(hash)
      entries = hash.map { |key, value| [key.to_s, value] }
      entries.sort_by! { |key, _| key.encode("UTF-16BE").unpack("n*") }
      body = entries.map { |key, value| "#{string(key)}:#{call(value)}" }.join(",")
      "{#{body}}"
    end

    def string(text)
      out = +'"'
      text.each_char do |char|
        code = char.ord
        if ESCAPES.key?(char)
          out << ESCAPES[char]
        elsif code < 0x20
          out << format("\\u%04x", code)
        else
          out << char
        end
      end
      out << '"'
      out
    end

    # ECMAScript Number::toString formatting of a finite IEEE 754 double, as
    # required by RFC 8785 section 3.2.2.3.
    def number(value)
      raise ArgumentError, "JCS does not allow NaN or Infinity" unless value.finite?
      return "0" if value.zero?

      sign = value.negative? ? "-" : ""
      mantissa, exp_part = value.abs.to_s.downcase.split("e")
      exponent = exp_part ? exp_part.to_i : 0
      int_part, frac_part = mantissa.split(".")
      frac_part ||= ""
      digits = "#{int_part}#{frac_part}".sub(/\A0+/, "")
      e10 = -frac_part.length + exponent
      trimmed = digits.sub(/0+\z/, "")
      e10 += digits.length - trimmed.length
      digits = trimmed.empty? ? "0" : trimmed

      k = digits.length
      n = e10 + k
      if k <= n && n <= 21
        "#{sign}#{digits}#{'0' * (n - k)}"
      elsif n.positive? && n <= 21
        "#{sign}#{digits[0, n]}.#{digits[n..]}"
      elsif n > -6 && n <= 0
        "#{sign}0.#{'0' * -n}#{digits}"
      else
        exponent_value = n - 1
        exp_sign = exponent_value.negative? ? "-" : "+"
        if k == 1
          "#{sign}#{digits}e#{exp_sign}#{exponent_value.abs}"
        else
          "#{sign}#{digits[0]}.#{digits[1..]}e#{exp_sign}#{exponent_value.abs}"
        end
      end
    end
  end
end
