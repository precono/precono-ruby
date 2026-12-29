# frozen_string_literal: true

require "json"

module Precono
  SCHEMA_VERSION = "0.1.0"

  autoload :DeepFreeze, File.expand_path("precono/deep_freeze", __dir__)
  autoload :Schema, File.expand_path("precono/schema", __dir__)
  autoload :Violation, File.expand_path("precono/violation", __dir__)
  autoload :ValidationError, File.expand_path("precono/validation_error", __dir__)
  autoload :Validator, File.expand_path("precono/validator", __dir__)
  autoload :Span, File.expand_path("precono/span", __dir__)
  autoload :Location, File.expand_path("precono/location", __dir__)
  autoload :RelatedDiagnostic, File.expand_path("precono/related_diagnostic", __dir__)
  autoload :Diagnostic, File.expand_path("precono/diagnostic", __dir__)
  autoload :Diagnostics, File.expand_path("precono/diagnostics", __dir__)
  autoload :Channel, File.expand_path("precono/channel", __dir__)
  autoload :LogEvent, File.expand_path("precono/log_event", __dir__)
  autoload :Registry, File.expand_path("precono/registry", __dir__)
  autoload :VERSION, File.expand_path("precono/version", __dir__) unless const_defined?(:VERSION, false)

  class << self
    # Validate a JSON-shaped hash against a Precono schema.
    # target: "diagnostic" | "location" | "channel" | "log_event" | "diagnostics" | "profile"
    # Returns an array of Precono::Violation.
    def validate(target, input)
      Validator.new.validate(target, input)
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
