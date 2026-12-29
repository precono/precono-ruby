# frozen_string_literal: true

require "digest"

module Precono
  # Derived computations over diagnostics: content keys, artifact filtering,
  # multiplicity escalation, attestations, profile digests and discovery.
  module Derived
    module_function

    # SHA-256 content key of a diagnostic: canonical JSON of {code,
    # input_digest?, location?}.
    def content_key(diagnostic, input_digest = nil)
      rep = diagnostic_hash(diagnostic)
      object = { "code" => rep["code"] }
      object["input_digest"] = input_digest unless input_digest.nil?
      object["location"] = rep["location"] if rep.key?("location") && !rep["location"].nil?
      Digest::SHA256.hexdigest(Precono.canonical_json(object))
    end

    # Keep the diagnostics whose location.artifact is one of +artifacts+.
    def filter_by_artifacts(diagnostics, artifacts)
      list = Array(artifacts)
      models = diagnostic_models(diagnostics)
      if diagnostics.is_a?(Diagnostics)
        Diagnostics.new(diagnostics: models.select { |d| artifact_in?(d, list) })
      else
        models.select { |d| artifact_in?(d, list) }
      end
    end

    # Escalate severity one step per additional occurrence of the same content
    # key, capped at error. All occurrences of a key share the escalated
    # severity derived from the key's total count (count 1 unchanged,
    # count 2 +1 step, count 3 +2 steps, count >= 4 error).
    def escalate_multiplicity(diagnostics, input_digest = nil)
      models = diagnostic_models(diagnostics)
      counts = Hash.new(0)
      models.each { |diagnostic| counts[content_key(diagnostic, input_digest)] += 1 }

      models.map do |diagnostic|
        count = counts[content_key(diagnostic, input_digest)]
        target = escalate_severity(diagnostic.severity, count - 1)
        if target == diagnostic.severity
          diagnostic
        else
          Diagnostic.from_hash(diagnostic.to_h.merge("severity" => target))
        end
      end
    end

    # Build an in-toto Statement attesting to a Diagnostics payload.
    def attestation(diagnostics, tool:, input_digest:)
      collection = diagnostics_collection(diagnostics)
      payload = collection.to_h
      subject_digest = Digest::SHA256.hexdigest(Precono.canonical_json(payload))
      keys = collection.diagnostics.map { |diagnostic| content_key(diagnostic) }.sort

      {
        "_type" => "https://in-toto.io/Statement/v1",
        "subject" => [
          { "name" => "precono-diagnostics", "digest" => { "sha256" => subject_digest } }
        ],
        "predicateType" => "https://precono.org/attestation/v1",
        "predicate" => {
          "tool" => Validator.stringify_keys(tool),
          "schema_version" => Precono::SCHEMA_VERSION,
          "input_digest" => { "algorithm" => "sha256", "value" => input_digest },
          "diagnostic_count" => collection.diagnostics.length,
          "content_keys" => keys
        }
      }
    end

    # Lowercase hex SHA-256 of the canonical JSON of a profile with the
    # top-level signature member removed.
    def profile_digest(profile)
      copy = Validator.stringify_keys(profile).dup
      copy.delete("signature")
      Digest::SHA256.hexdigest(Precono.canonical_json(copy))
    end

    # Public description of a profile fragment.
    def describe_profile(profile)
      input = Validator.stringify_keys(profile)
      codes = input["codes"].is_a?(Hash) ? input["codes"].keys.sort : []
      channels = Array(input["channels"]).filter_map do |channel|
        channel.is_a?(Hash) ? channel["name"] : nil
      end
      extensions = input["extensions"].is_a?(Hash) ? input["extensions"].keys.sort : []
      {
        "profile" => input["profile"],
        "profile_version" => input["profile_version"] || Precono::SCHEMA_VERSION,
        "source" => input["source"],
        "schema_version" => input["schema_version"],
        "codes" => codes,
        "channels" => channels,
        "extensions" => extensions,
        "code_prefixes" => Array(input["code_prefixes"])
      }
    end

    # ---- helpers -----------------------------------------------------------

    def diagnostic_hash(diagnostic)
      return diagnostic.to_h if diagnostic.respond_to?(:to_h)

      Validator.stringify_keys(diagnostic)
    end

    def diagnostic_models(diagnostics)
      list =
        case diagnostics
        when Diagnostics then diagnostics.diagnostics
        when Array then diagnostics
        else [diagnostics]
        end
      list.map { |item| item.is_a?(Diagnostic) ? item : Diagnostic.from_hash(item) }
    end

    def diagnostics_collection(value)
      case value
      when Diagnostics then value
      when Array then Diagnostics.new(diagnostics: value)
      when Hash
        if value.key?("diagnostics") || value.key?(:diagnostics)
          Diagnostics.from_hash(value)
        else
          Diagnostics.new(diagnostics: [value])
        end
      else
        raise ArgumentError, "cannot build Diagnostics payload from #{value.class}"
      end
    end

    def artifact_in?(diagnostic, artifacts)
      artifact = diagnostic.location && diagnostic.location.artifact
      !artifact.nil? && artifacts.include?(artifact)
    end

    SEVERITY_ORDER = %w[hint info warning error].freeze

    def escalate_severity(severity, steps)
      index = SEVERITY_ORDER.index(severity)
      return severity if index.nil? || steps <= 0

      SEVERITY_ORDER[[index + steps, SEVERITY_ORDER.length - 1].min]
    end
  end
end
