# frozen_string_literal: true

module Precono
  # A diagnostics baseline: a set of content keys with their occurrence
  # counts, persisted as {"schema_version": "0.3.0", "keys": {<hex>: <count>}}.
  class Baseline < Data.define(:schema_version, :keys)
    def initialize(keys: {}, schema_version: Precono::SCHEMA_VERSION)
      normalized = {}
      if keys.is_a?(Hash)
        keys.each do |key, count|
          unless key.is_a?(String) && count.is_a?(Integer) && count >= 0
            raise ValidationError.new([Violation.new(pointer: "/keys/#{key}", keyword: "type")])
          end

          normalized[key] = count
        end
      else
        raise ValidationError.new([Violation.new(pointer: "/keys", keyword: "type")])
      end

      super(
        schema_version: schema_version.to_s.freeze,
        keys: DeepFreeze.call(normalized.sort.to_h)
      )
    end

    def self.empty
      new(keys: {})
    end

    def self.from_hash(hash)
      input = Validator.stringify_keys(hash)
      unless input.is_a?(Hash) && input["keys"].is_a?(Hash)
        raise ValidationError.new([Violation.new(pointer: "/keys", keyword: "required")])
      end

      new(keys: input["keys"], schema_version: input.fetch("schema_version", Precono::SCHEMA_VERSION))
    end

    def self.from_json(json)
      parsed = JSON.parse(json)
      unless parsed.is_a?(Hash)
        raise ValidationError.new([Violation.new(pointer: "", keyword: "type")])
      end

      from_hash(parsed)
    end

    def to_h
      { "schema_version" => schema_version, "keys" => keys }
    end

    def to_json(*_args)
      JSON.generate(to_h)
    end

    # Compare a run of diagnostics with this baseline.
    def diff(diagnostics, input_digest = nil)
      counts = key_counts(diagnostics, input_digest)
      run_keys = counts.keys
      base_keys = keys.keys
      {
        "new" => (run_keys - base_keys).sort,
        "resolved" => (base_keys - run_keys).sort,
        "unchanged" => (run_keys & base_keys).sort,
        "counts" => counts.sort.to_h
      }
    end

    # Return a new baseline containing the run's keys and counts.
    def update(diagnostics, input_digest = nil)
      self.class.new(keys: key_counts(diagnostics, input_digest),
                     schema_version: schema_version)
    end

    private

    def key_counts(diagnostics, input_digest)
      counts = Hash.new(0)
      Derived.diagnostic_models(diagnostics).each do |diagnostic|
        counts[Derived.content_key(diagnostic, input_digest)] += 1
      end
      counts
    end
  end
end
