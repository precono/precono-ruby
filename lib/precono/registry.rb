# frozen_string_literal: true

module Precono
  # A registry aggregates profile fragments declared by libraries: their
  # sources, code dictionary, extension declarations and channels. A host (for
  # example metanorma) builds a Registry from the providers it knows about and
  # validates messages against it; libraries never depend on the host.
  class Registry
    attr_reader :profiles

    def initialize(profiles = [])
      @profiles = DeepFreeze.call(Array(profiles))
      freeze
    end

    def validate(target, input)
      Validator.new.validate_with_registry(target, input, profiles)
    end

    def sources
      profiles.filter_map { |profile| profile["source"] if profile.is_a?(Hash) }.uniq
    end

    def codes
      profiles.each_with_object({}) do |profile, out|
        next unless profile.is_a?(Hash) && profile["codes"].is_a?(Hash)

        profile["codes"].each { |code, entry| out[code] = entry }
      end
    end

    def extensions
      profiles.each_with_object({}) do |profile, out|
        next unless profile.is_a?(Hash) && profile["extensions"].is_a?(Hash)

        profile["extensions"].each { |key, declaration| out[key] = declaration }
      end
    end

    def channels
      profiles.flat_map do |profile|
        profile.is_a?(Hash) && profile["channels"].is_a?(Array) ? profile["channels"] : []
      end
    end
  end
end
