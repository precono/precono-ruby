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
  SCHEMA_VERSION = "0.3.0"

  autoload :DeepFreeze, File.expand_path("precono/deep_freeze", __dir__)
  autoload :SchemaData, File.expand_path("precono/schema_data", __dir__)
  autoload :Schema, File.expand_path("precono/schema", __dir__)
  autoload :Violation, File.expand_path("precono/violation", __dir__)
  autoload :ValidationError, File.expand_path("precono/validation_error", __dir__)
  autoload :Dispatch, File.expand_path("precono/dispatch", __dir__)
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
  autoload :StreamEnvelope, File.expand_path("precono/stream_envelope", __dir__)
  autoload :Registry, File.expand_path("precono/registry", __dir__)
  autoload :Selector, File.expand_path("precono/selector", __dir__)
  autoload :FilterRule, File.expand_path("precono/filter_rule", __dir__)
  autoload :RoutingRule, File.expand_path("precono/routing_rule", __dir__)
  autoload :Policy, File.expand_path("precono/policy", __dir__)
  autoload :Baseline, File.expand_path("precono/baseline", __dir__)
  autoload :Derived, File.expand_path("precono/derived", __dir__)
  autoload :Projections, File.expand_path("precono/projections", __dir__)
  autoload :SarifImport, File.expand_path("precono/sarif_import", __dir__)
  autoload :Stream, File.expand_path("precono/stream", __dir__)
  autoload :Federation, File.expand_path("precono/federation", __dir__)
  autoload :FixApplier, File.expand_path("precono/fix_applier", __dir__)
  autoload :AgentContext, File.expand_path("precono/agent_context", __dir__)
  autoload :Migration, File.expand_path("precono/migration", __dir__)
  autoload :CIOutputs, File.expand_path("precono/ci_outputs", __dir__)
  autoload :Classification, File.expand_path("precono/classification", __dir__)
  autoload :Redaction, File.expand_path("precono/redaction", __dir__)
  autoload :Jsonl, File.expand_path("precono/jsonl", __dir__)
  autoload :CLI, File.expand_path("precono/cli", __dir__)
  autoload :VERSION, File.expand_path("precono/version", __dir__) unless const_defined?(:VERSION, false)
  autoload :Native, File.expand_path("precono/native", __dir__)

  class << self
    # Validate a JSON-shaped hash against a Precono schema.
    # target: "diagnostic" | "location" | "channel" | "log_event" | "diagnostics"
    #         | "provenance" | "stream_envelope" | "policy" | "profile"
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
    # namespace, metadata extension declarations). In strict mode, diagnostic
    # codes are also checked against the profile's code dictionary.
    def validate_with_registry(target, input, profiles, strict: false)
      Registry.new(profiles).validate(target, input, strict: strict)
    end

    # ---- Policy grammar and evaluation -------------------------------------

    def parse_filter(expr)
      Policy.parse_filter(expr)
    end

    def parse_routing(expr)
      Policy.parse_routing(expr)
    end

    def parse_policy(doc)
      Policy.from_hash(doc)
    end

    def evaluate_policy(policy, message, now)
      Policy.evaluate(policy, message, now)
    end

    def apply_policy(policy, messages, now)
      Policy.apply(policy, messages, now)
    end

    # ---- Derived computations ----------------------------------------------

    def content_key(diagnostic, input_digest = nil)
      Derived.content_key(diagnostic, input_digest)
    end

    def filter_by_artifacts(diagnostics, artifacts)
      Derived.filter_by_artifacts(diagnostics, artifacts)
    end

    def escalate_multiplicity(diagnostics, input_digest = nil)
      Derived.escalate_multiplicity(diagnostics, input_digest)
    end

    def attestation(diagnostics, tool:, input_digest:)
      Derived.attestation(diagnostics, tool: tool, input_digest: input_digest)
    end

    def profile_digest(profile)
      Derived.profile_digest(profile)
    end

    def describe_profile(profile)
      Derived.describe_profile(profile)
    end

    def resolve_code(code, profiles = [])
      Registry.new(profiles).resolve_code(code)
    end

    # ---- Export projections ------------------------------------------------

    def to_sarif(diagnostics)
      Projections.to_sarif(diagnostics)
    end

    def to_lsp(diagnostics, documents = {})
      Projections.to_lsp(diagnostics, documents)
    end

    def to_lsp_code_actions(diagnostics, documents = {})
      Projections.to_lsp_code_actions(diagnostics, documents)
    end

    def to_otlp(diagnostics)
      Projections.to_otlp(diagnostics)
    end

    # ---- SARIF ingestion ---------------------------------------------------

    def from_sarif(sarif)
      SarifImport.from_sarif(sarif)
    end

    # ---- Stream helpers ----------------------------------------------------

    def encode_stream(messages, process: nil, correlation_id: nil, timestamp: nil, start_seq: 0)
      Stream.encode(messages, process: process, correlation_id: correlation_id,
                              timestamp: timestamp, start_seq: start_seq)
    end

    def decode_stream(jsonl)
      Stream.decode(jsonl)
    end

    def sink_from_env(env)
      Stream.sink_from_env(env)
    end

    def correlation_id_from_env(env)
      Stream.correlation_id_from_env(env)
    end

    # ---- Federation helpers ------------------------------------------------

    def negotiate_schema(offered, supported)
      Federation.negotiate_schema(offered, supported)
    end

    def profile_trust(profile, trusted_keys, revoked_keyids)
      Federation.profile_trust(profile, trusted_keys, revoked_keyids)
    end

    # ---- Fix applier -------------------------------------------------------

    def apply_fixes(sources, diagnostics, unsafe = false)
      FixApplier.apply_fixes(sources, diagnostics, unsafe)
    end

    # ---- Agent context -----------------------------------------------------

    def to_agent_context(diagnostics, budget = nil)
      AgentContext.to_agent_context(diagnostics, budget)
    end

    # ---- Schema migration --------------------------------------------------

    def migrate(document)
      Migration.migrate(document)
    end

    # ---- CI-native outputs -------------------------------------------------

    def to_github_annotations(diagnostics)
      CIOutputs.to_github_annotations(diagnostics)
    end

    def to_junit(diagnostics)
      CIOutputs.to_junit(diagnostics)
    end

    def to_checkstyle(diagnostics)
      CIOutputs.to_checkstyle(diagnostics)
    end

    def to_codeclimate(diagnostics)
      CIOutputs.to_codeclimate(diagnostics)
    end

    # ---- Data classification and redaction ---------------------------------

    def most_restrictive_classification(*labels)
      Classification.most_restrictive(*labels)
    end

    def classification_rank(label)
      Classification.rank(label)
    end

    def redact(value, max_classification:, extensions: {}, channels: [])
      Redaction.redact(value, max_classification: max_classification,
                              extensions: extensions, channels: channels)
    end

    alias restrict redact

    def restrict_for_sink(messages, max_classification:, extensions: {}, channels: [])
      Redaction.restrict_for_sink(messages, max_classification: max_classification,
                                            extensions: extensions, channels: channels)
    end

    def sink_allows?(max_classification, message, extensions: {}, channels: [])
      Redaction.sink_allows?(max_classification, message, extensions: extensions, channels: channels)
    end

    def message_classification(message, extensions: {}, channels: [])
      Redaction.message_classification(message, extensions: extensions, channels: channels)
    end
  end

  SEVERITIES = Schema.enum_values("severity")
  LEVELS = Schema.enum_values("level")
  STATUSES = Schema.enum_values("status")
  CLASSIFICATIONS = Schema.enum_values("classification")
  APPLICABILITIES = Schema.enum_values("applicability")
end
