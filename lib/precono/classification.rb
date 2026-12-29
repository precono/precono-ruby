# frozen_string_literal: true

module Precono
  # Data classification labels ordered least to most restrictive:
  # public < internal < private < secret. The most restrictive label in scope
  # wins.
  module Classification
    LABELS = %w[public internal private secret].freeze
    RANK = LABELS.each_with_index.to_h.freeze

    module_function

    # Integer rank of a label, or nil when unknown/absent.
    def rank(label)
      return nil if label.nil?

      RANK[label.to_s]
    end

    # Return the most restrictive of the given labels; nil when none is given.
    # Unknown labels raise ArgumentError.
    def most_restrictive(*labels)
      present = labels.flatten.compact
      return nil if present.empty?

      present.each do |label|
        next if RANK.key?(label.to_s)

        raise ArgumentError, "unknown classification label: #{label.inspect}"
      end
      present.max_by { |label| RANK[label.to_s] }.to_s
    end

    # True when +label+ is strictly more restrictive than +max+. A nil label
    # (unclassified) is treated as public; a nil +max+ imposes no restriction.
    def exceeds?(label, max)
      return false if max.nil?

      label_rank = rank(label)
      max_rank = rank(max)
      raise ArgumentError, "unknown classification label: #{label.inspect}" if label_rank.nil? && !label.nil?

      raise ArgumentError, "unknown classification label: #{max.inspect}" if max_rank.nil?

      (label_rank || 0) > max_rank
    end

    # Normalize a declaration value to a label: either a label string or a
    # declaration hash carrying a "classification" member.
    def label_of(declaration)
      case declaration
      when String then declaration
      when Hash then declaration["classification"] || declaration[:classification]
      else nil
      end
    end
  end
end
