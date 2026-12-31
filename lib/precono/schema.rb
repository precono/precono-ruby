# frozen_string_literal: true

module Precono
  # Exposes the JSON Schema documents embedded in SchemaData (deeply frozen)
  # to the validator. The embedded sources are generated from the
  # precono-schema submodule and parsed once at require time into frozen
  # constants so the same objects can be shared across Ractors without any
  # filesystem read at require time.
  class Schema
    ROOT = File.expand_path("../..", __dir__).freeze
    SCHEMA_ROOT = File.join(ROOT, "precono-schema").freeze
    SCHEMA_DIR = File.join(SCHEMA_ROOT, "schema").freeze

    def self.load_schema(filename)
      source = SchemaData::SOURCES.fetch(filename) do
        raise ArgumentError, "unknown embedded Precono schema: #{filename.inspect}"
      end
      DeepFreeze.call(JSON.parse(source))
    end

    def self.load_enums
      load_schema("enums.json")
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
    MANIFEST = load_schema("manifest.json")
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

    # Embedded JSON source of a schema target, or nil when unknown.
    def self.schema_target_source(name)
      filename =
        case name
        when "manifest"
          "manifest.json"
        when "enums"
          "enums.json"
        when "dictionary_data"
          "dictionary.json"
        else
          relative = MANIFEST.fetch("schemas")[name]
          relative && File.basename(relative)
        end
      filename && SchemaData::SOURCES[filename]
    end

    # Filesystem path of a schema target, or nil when unknown. The embedded
    # sources are authoritative; this reference path remains available for
    # tooling that wants the source files from the submodule.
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
