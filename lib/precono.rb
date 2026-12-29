# frozen_string_literal: true

require "json"

# Ruby < 3.2 has no Data.define — the frozen value-object constructor the
# Precono models are built on. This shim provides the part of the Data API
# the runtime uses: define(*members) returns a class whose instances are
# frozen, take their member values as keywords (or positionally), expose a
# reader per member, and compare by class and member values. The methods
# are plain `def`s (class_eval strings): methods defined by a block are
# un-shareable Procs on Ruby 3.1 and cannot be called inside a Ractor.
unless defined?(Data)
  class Data
    def self.define(*members)
      klass = Struct.new(*members)
      klass.class_eval <<~RUBY, __FILE__, __LINE__ + 1
        def initialize(*args, **kwargs)
          values =
            if !kwargs.empty? && args.empty?
              members.map do |member|
                kwargs.fetch(member) do
                  raise ArgumentError, "missing keyword: \#{member}"
                end
              end
            elsif kwargs.empty? && args.length == members.length
              args
            else
              raise ArgumentError,
                "wrong number of arguments (given \#{args.length}, expected \#{members.length})"
            end
          super(*values)
        end

        def self.new(*args, **kwargs)
          object = allocate
          object.__send__(:initialize, *args, **kwargs)
          object.freeze
        end
      RUBY
      klass
    end
  end
end

module Precono
  SCHEMA_VERSION = "0.2.0"

  autoload :DeepFreeze, File.expand_path("precono/deep_freeze", __dir__)
  autoload :Schema, File.expand_path("precono/schema", __dir__)
  autoload :Violation, File.expand_path("precono/violation", __dir__)
  autoload :ValidationError, File.expand_path("precono/validation_error", __dir__)
  autoload :Validator, File.expand_path("precono/validator", __dir__)
  autoload :Position, File.expand_path("precono/position", __dir__)
  autoload :Range, File.expand_path("precono/range", __dir__)
  autoload :Location, File.expand_path("precono/location", __dir__)
  autoload :CanonicalJson, File.expand_path("precono/canonical_json", __dir__)
  autoload :RelatedDiagnostic, File.expand_path("precono/related_diagnostic", __dir__)
  autoload :Diagnostic, File.expand_path("precono/diagnostic", __dir__)
  autoload :Diagnostics, File.expand_path("precono/diagnostics", __dir__)
  autoload :Channel, File.expand_path("precono/channel", __dir__)
  autoload :LogEvent, File.expand_path("precono/log_event", __dir__)
  autoload :Registry, File.expand_path("precono/registry", __dir__)
  autoload :Jsonl, File.expand_path("precono/jsonl", __dir__)
  autoload :CLI, File.expand_path("precono/cli", __dir__)
  autoload :VERSION, File.expand_path("precono/version", __dir__) unless const_defined?(:VERSION, false)

  class << self
    # Validate a JSON-shaped hash against a Precono schema.
    # target: "diagnostic" | "location" | "channel" | "log_event" | "diagnostics" | "profile"
    # Returns an array of Precono::Violation.
    def validate(target, input)
      Validator.new.validate(target, input)
    end

    # RFC 8785 (JCS) canonical JSON of a JSON-shaped value.
    def canonical_json(value)
      CanonicalJson.call(value)
    end

    # Validate a profile fragment (metaschema + namespace lint rules).
    def validate_profile(profile)
      Validator.new.validate_profile(profile)
    end

    # Validate a message against a profile registry (source ownership, code
    # namespace, metadata extension declarations).
    def validate_with_registry(target, input, profiles)
      Registry.new(profiles).validate(target, input)
    end
  end

  SEVERITIES = Schema.enum_values("severity")
  LEVELS = Schema.enum_values("level")
  STATUSES = Schema.enum_values("status")
end
