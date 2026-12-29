# frozen_string_literal: true

module Precono
  # Loads the JSON Schema files shipped in the gem's schema/ directory and
  # exposes them (deeply frozen) to the validator. Everything is loaded once at
  # require time into frozen constants so the same objects can be shared across
  # Ractors.
  class Schema
    ROOT = File.expand_path("../..", __dir__).freeze
    SCHEMA_ROOT = File.join(ROOT, "precono-schema").freeze
    SCHEMA_DIR = File.join(SCHEMA_ROOT, "schema").freeze

    def self.load_schema(filename)
      DeepFreeze.call(JSON.parse(File.read(File.join(SCHEMA_DIR, filename))))
    end

    def self.load_enums
      DeepFreeze.call(JSON.parse(File.read(File.join(SCHEMA_DIR, "enums.json"))))
    end

    DIAGNOSTIC = load_schema("diagnostic.schema.json")
    LOCATION = load_schema("location.schema.json")
    CHANNEL = load_schema("channel.schema.json")
    LOG_EVENT = load_schema("log_event.schema.json")
    DIAGNOSTICS = load_schema("diagnostics.schema.json")
    PROFILE = load_schema("profile.schema.json")
    PROVENANCE = load_schema("provenance.schema.json")
    STREAM_ENVELOPE = load_schema("stream_envelope.schema.json")
    POLICY = load_schema("policy.schema.json")
    ENUMS_DOC = load_enums
    MANIFEST = DeepFreeze.call(JSON.parse(File.read(File.join(SCHEMA_ROOT, "manifest.json"))))
    EXTRA_TARGETS = %w[enums dictionary_data manifest].freeze

    BY_FILE = {
      "diagnostic.schema.json" => DIAGNOSTIC,
      "location.schema.json" => LOCATION,
      "channel.schema.json" => CHANNEL,
      "log_event.schema.json" => LOG_EVENT,
      "diagnostics.schema.json" => DIAGNOSTICS,
      "profile.schema.json" => PROFILE,
      "provenance.schema.json" => PROVENANCE,
      "stream_envelope.schema.json" => STREAM_ENVELOPE,
      "policy.schema.json" => POLICY
    }.freeze

    TARGETS = {
      "diagnostic" => DIAGNOSTIC,
      "location" => LOCATION,
      "channel" => CHANNEL,
      "log_event" => LOG_EVENT,
      "diagnostics" => DIAGNOSTICS,
      "profile" => PROFILE,
      "provenance" => PROVENANCE,
      "stream_envelope" => STREAM_ENVELOPE,
      "policy" => POLICY
    }.freeze

    def self.document_for(target)
      TARGETS.fetch(target.to_s) { raise ArgumentError, "unknown Precono target: #{target.inspect}" }
    end

    def self.resolve_ref(ref)
      BY_FILE.fetch(ref) { raise ArgumentError, "unknown Precono schema reference: #{ref.inspect}" }
    end

    def self.enum_values(name)
      ENUMS_DOC.fetch("enums").fetch(name.to_s).fetch("values")
    end

    # Names accepted by `precono schema NAME`: the manifest schema targets plus
    # enums, dictionary_data and manifest.
    def self.schema_target_names
      MANIFEST.fetch("schemas").keys + EXTRA_TARGETS
    end

    # Filesystem path of an embedded schema target, or nil when unknown.
    def self.schema_target_path(name)
      case name
      when "manifest"
        File.join(SCHEMA_ROOT, "manifest.json")
      when "enums"
        File.join(SCHEMA_ROOT, MANIFEST.dig("vocabulary", "enums"))
      when "dictionary_data"
        File.join(SCHEMA_ROOT, MANIFEST.dig("vocabulary", "dictionary"))
      else
        relative = MANIFEST.fetch("schemas")[name]
        relative && File.join(SCHEMA_ROOT, relative)
      end
    end
  end
end
