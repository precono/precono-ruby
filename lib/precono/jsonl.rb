# frozen_string_literal: true

module Precono
  # Newline-delimited JSON helpers shared by stream models.
  module Jsonl
    module_function

    # Serialize objects responding to +to_h+ as one canonical (RFC 8785) JSON
    # object per line, each line terminated by LF.
    def encode(items)
      items.map { |item| "#{Precono.canonical_json(item.to_h)}\n" }.join
    end

    # Parse a JSONL string, ignoring blank lines, and collect the result of
    # yielding each non-blank line to the caller's block.
    def decode(string)
      string.to_s.each_line.filter_map do |line|
        next if line.strip.empty?

        yield line
      end
    end
  end
end
