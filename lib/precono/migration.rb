# frozen_string_literal: true

module Precono
  # Migrates 0.1/0.2 Precono documents to the 0.3.0 wire shape: bumps legacy
  # schema_version values and rewrites legacy Location fields (document,
  # element_id, line, column, span) into artifact/pointer/range.
  module Migration
    module_function

    LEGACY_VERSION = /\A0\.[12]\.[0-9]+\z/.freeze
    LEGACY_LOCATION_KEYS = %w[document element_id line column span].freeze
    LOCATION_KEYS = %w[
      artifact range pointer pointer_scheme symbol context
      document element_id line column span
      @context @type @id unmapped
    ].freeze
    EXTENSION_KEY = /\A[a-z][a-z0-9_]*\.[a-z][a-z0-9_]*\z/.freeze

    def migrate(document)
      migrate_value(document, location: false, root: true)
    end

    def migrate_value(value, location:, root:)
      case value
      when Hash
        source = {}
        value.each { |key, item| source[key.to_s] = item }
        source = migrate_location(source) if location || (root && root_location?(source))

        source.each_with_object({}) do |(key, item), out|
          if key == "schema_version" && item.is_a?(String) && LEGACY_VERSION.match?(item)
            item = Precono::SCHEMA_VERSION.dup
          end
          out[key] = migrate_value(item, location: key == "location", root: false)
        end
      when Array
        value.map { |item| migrate_value(item, location: false, root: false) }
      when String
        value.dup
      else
        value
      end
    end

    def root_location?(hash)
      keys = hash.keys
      return false unless keys.any? { |key| LEGACY_LOCATION_KEYS.include?(key) }

      keys.all? { |key| LOCATION_KEYS.include?(key) || EXTENSION_KEY.match?(key) }
    end

    def migrate_location(location)
      if location.key?("document")
        location["artifact"] = location["document"] unless location.key?("artifact")
        location.delete("document")
      end

      if location.key?("element_id")
        unless location.key?("pointer")
          location["pointer"] = location["element_id"]
          location["pointer_scheme"] = "element-id"
        end
        location.delete("element_id")
      end

      migrate_range(location)
      LEGACY_LOCATION_KEYS.each { |key| location.delete(key) }
      location
    end

    def migrate_range(location)
      if location.key?("span")
        span = location["span"]
        span = Validator.stringify_keys(span) if span.is_a?(Hash)
        if span.is_a?(Hash) && span.key?("start") && span.key?("end")
          location["range"] = {
            "start" => { "offset" => span["start"] },
            "end" => { "offset" => span["end"] }
          }
        end
      elsif location.key?("line") || location.key?("column")
        position = {}
        position["line"] = location["line"] if location["line"].is_a?(Integer)
        position["column"] = location["column"] if location["column"].is_a?(Integer)
        unless position.empty?
          location["range"] = {
            "start" => position.dup,
            "end" => position.dup
          }
        end
      end
    end
  end
end
