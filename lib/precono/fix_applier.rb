# frozen_string_literal: true

module Precono
  # Applies machine-applicable Diagnostic fixes to artifact sources. Edit
  # offsets count Unicode scalar values; conflicting edits are skipped.
  module FixApplier
    module_function

    # Apply the fixes carried by +diagnostics+ to +sources+ (artifact string
    # -> text). Returns {"sources" => {...}, "applied" => n, "skipped" => n}.
    def apply_fixes(sources, diagnostics, unsafe = false)
      source_texts = normalize_sources(sources)
      accepted = Hash.new { |hash, key| hash[key] = [] }
      applied = 0
      skipped = 0

      diagnostics_list(diagnostics).each do |diagnostic|
        fix = fix_for(diagnostic)
        next unless fix.is_a?(Hash)

        fix = Validator.stringify_keys(fix)
        edits = fix["edits"]
        next unless edits.is_a?(Array) && !edits.empty?

        applicability = fix["applicability"]
        edits.each do |edit|
          edit = edit.is_a?(Hash) ? Validator.stringify_keys(edit) : {}
          unless applicable?(applicability, unsafe)
            skipped += 1
            next
          end

          location = edit["location"]
          artifact, range = artifact_and_range(location)
          unless !artifact.nil? && source_texts.key?(artifact)
            skipped += 1
            next
          end

          bounds = offset_bounds(range, source_texts[artifact])
          if bounds.nil?
            skipped += 1
            next
          end

          start_offset, end_offset = bounds
          if conflicts?(accepted[artifact], start_offset, end_offset)
            skipped += 1
            next
          end

          accepted[artifact] << [start_offset, end_offset, edit["replacement"].to_s]
          applied += 1
        end
      end

      result_sources = {}
      source_texts.each do |artifact, text|
        result_sources[artifact] = apply_edits(text, accepted[artifact])
      end

      { "sources" => result_sources, "applied" => applied, "skipped" => skipped }
    end

    def normalize_sources(sources)
      return {} unless sources.is_a?(Hash)

      sources.each_with_object({}) do |(artifact, text), out|
        out[artifact.to_s] = text.to_s
      end
    end

    def diagnostics_list(diagnostics)
      case diagnostics
      when nil then []
      when Diagnostics then diagnostics.diagnostics
      when Diagnostic then [diagnostics]
      when Array then diagnostics
      when Hash
        input = Validator.stringify_keys(diagnostics)
        if input["diagnostics"].is_a?(Array)
          input["diagnostics"]
        else
          [diagnostics]
        end
      else
        raise ArgumentError, "cannot apply fixes to diagnostics of #{diagnostics.class}"
      end
    end

    def fix_for(diagnostic)
      return diagnostic.fix if diagnostic.is_a?(Diagnostic)
      return nil unless diagnostic.is_a?(Hash)

      Validator.stringify_keys(diagnostic)["fix"]
    end

    def applicable?(applicability, unsafe)
      case applicability
      when "safe" then true
      when "unsafe" then unsafe ? true : false
      else false
      end
    end

    def artifact_and_range(location)
      return [nil, nil] unless location.is_a?(Hash)

      location = Validator.stringify_keys(location)
      [location["artifact"], location["range"]]
    end

    # [start_offset, end_offset] when the range carries valid integer offsets
    # within text, else nil (line/column-only ranges are unsupported).
    def offset_bounds(range, text)
      range = range.to_h if range.is_a?(Range)
      return nil unless range.is_a?(Hash)

      range = Validator.stringify_keys(range)
      start_position = position_hash(range["start"])
      end_position = position_hash(range["end"])
      return nil if start_position.nil? || end_position.nil?

      start_offset = start_position["offset"]
      end_offset = end_position["offset"]
      return nil unless start_offset.is_a?(Integer) && end_offset.is_a?(Integer)

      length = text.each_char.count
      return nil unless start_offset >= 0 && end_offset >= start_offset && end_offset <= length

      [start_offset, end_offset]
    end

    def position_hash(position)
      case position
      when Hash then Validator.stringify_keys(position)
      when Position then position.to_h
      end
    end

    def conflicts?(accepted, start_offset, end_offset)
      accepted.any? do |other_start, other_end, _replacement|
        (start_offset < other_end && other_start < end_offset) || start_offset == other_start
      end
    end

    def apply_edits(text, edits)
      return text if edits.empty?

      chars = text.chars
      output = +""
      cursor = 0
      edits.sort_by { |start_offset, _end_offset, _replacement| start_offset }.each do |start_offset, end_offset, replacement|
        output << chars[cursor...start_offset].join if start_offset > cursor
        output << replacement
        cursor = end_offset
      end
      output << chars[cursor..].join if cursor < chars.length
      output
    end
  end
end
