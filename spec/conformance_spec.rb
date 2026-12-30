# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe "Precono conformance testsuite" do
  suite_root = File.expand_path("../testsuite", __dir__)
  manifest = JSON.parse(File.read(File.join(suite_root, "manifest.json")))
  vectors = manifest["files"].transform_values do |relative|
    JSON.parse(File.read(File.join(suite_root, relative)))
  end

  parsers = {
    "diagnostic" => Precono::Diagnostic,
    "location" => Precono::Location,
    "channel" => Precono::Channel,
    "log_event" => Precono::LogEvent,
    "diagnostics" => Precono::Diagnostics,
    "stream_envelope" => Precono::StreamEnvelope
  }.freeze

  def error_pairs(violations)
    violations.map { |violation| [violation.pointer, violation.keyword] }
  end

  it "loads the testsuite for the current schema version" do
    expect(manifest["schema_version"]).to eq(Precono::SCHEMA_VERSION)
  end

  it "covers every manifest vector file" do
    expect(vectors.keys).to match_array(%w[
      valid invalid roundtrip unmapped enums profiles jsonld canonical
      projections derived policy stream federation fixes agent migrate
      ci_outputs sarif_import
    ])
  end

  describe "valid vectors" do
    vectors["valid"]["cases"].each do |kase|
      it "accepts #{kase['id']}" do
        expect(Precono.validate(kase["target"], kase["input"])).to be_empty
        parser = parsers[kase["target"]]
        next if parser.nil?

        model = parser.from_hash(kase["input"])
        expect(model).not_to be_nil
      end
    end
  end

  describe "invalid vectors" do
    vectors["invalid"]["cases"].each do |kase|
      it "rejects #{kase['id']}" do
        pairs = error_pairs(Precono.validate(kase["target"], kase["input"]))
        kase["errors"].each do |expected|
          expect(pairs).to include([expected["pointer"], expected["keyword"]])
        end
        parser = parsers[kase["target"]]
        next if parser.nil?

        expect { parser.from_hash(kase["input"]) }.to raise_error(Precono::ValidationError)
      end
    end
  end

  describe "roundtrip vectors" do
    vectors["roundtrip"]["cases"].each do |kase|
      it "round-trips #{kase['id']}" do
        klass = parsers.fetch(kase["target"])
        model = klass.from_hash(kase["input"])
        expect(model.to_h).to eq(kase["output"])
        expect(JSON.parse(model.to_json)).to eq(kase["output"])
        expect(klass.from_hash(kase["output"]).to_h).to eq(kase["output"])
      end
    end
  end

  describe "unmapped vectors" do
    vectors["unmapped"]["cases"].each do |kase|
      it "preserves unmapped fields for #{kase['id']}" do
        klass = parsers.fetch(kase["target"])
        model = klass.from_hash(kase["input"])
        expect(model.unmapped).to eq(kase["unmapped"])
        expect(model.to_h).to eq(kase["output"])
      end
    end
  end

  describe "jsonld vectors" do
    vectors["jsonld"]["cases"].each do |kase|
      it "round-trips JSON-LD keywords for #{kase['id']}" do
        klass = parsers.fetch(kase["target"])
        model = klass.from_hash(kase["input"])
        expect(model.to_h).to eq(kase["output"])
        expect(model.unmapped).to eq({})
        expect(klass.from_hash(kase["output"]).to_h).to eq(kase["output"])
      end
    end
  end

  describe "canonical vectors" do
    vectors["canonical"]["cases"].each do |kase|
      it "canonicalizes #{kase['id']}" do
        expect(Precono.canonical_json(kase["input"])).to eq(kase["output"])
      end
    end
  end

  describe "enum vectors" do
    constants = {
      "severity" => Precono::SEVERITIES,
      "level" => Precono::LEVELS,
      "status" => Precono::STATUSES,
      "classification" => Precono::CLASSIFICATIONS,
      "applicability" => Precono::APPLICABILITIES
    }.freeze

    vectors["enums"]["enums"].each do |name, entry|
      it "exposes the #{name} vocabulary" do
        expect(constants.fetch(name)).to eq(entry["accepted"])

        entry["rejected"].each do |rejected|
          probes = case name
                   when "severity"
                     [["diagnostic", { "code" => "ACME_PARSE_ERROR", "severity" => rejected,
                                     "message" => "m", "source" => "acme" }, "/severity"]]
                   when "status"
                     [["diagnostic", { "code" => "ACME_PARSE_ERROR", "severity" => "error",
                                     "message" => "m", "source" => "acme", "status" => rejected },
                       "/status"]]
                   when "level"
                     [["channel", { "name" => "globex.compile", "level" => rejected,
                                  "source" => "globex" }, "/level"]]
                   when "classification"
                     [
                       ["diagnostic", { "code" => "ACME_PARSE_ERROR", "severity" => "error",
                                      "message" => "m", "source" => "acme",
                                      "classification" => rejected }, "/classification"],
                       ["channel", { "name" => "globex.compile", "level" => "info",
                                   "source" => "globex", "classification" => rejected },
                        "/classification"],
                       ["log_event", { "timestamp" => "2026-12-29T02:00:00Z",
                                     "channel" => "globex.compile", "level" => "info",
                                     "classification" => rejected }, "/classification"]
                     ]
                   when "applicability"
                     [["diagnostic", { "code" => "ACME_PARSE_ERROR", "severity" => "error",
                                     "message" => "m", "source" => "acme",
                                     "fix" => { "applicability" => rejected, "edits" => [] } },
                       "/fix/applicability"]]
                   end
          probes.each do |target, input, pointer|
            expect(error_pairs(Precono.validate(target, input))).to include([pointer, "enum"])
          end
        end
      end
    end
  end

  describe "profile vectors" do
    profile_doc = vectors["profiles"]

    profile_doc["cases"].each do |kase|
      it "handles #{kase['id']}" do
        violations = if kase["validate"] == "profile"
                       profile = if kase["profile"].is_a?(String)
                                   profile_doc["profiles"].fetch(kase["profile"])
                                 else
                                   kase["profile"]
                                 end
                       Precono.validate_profile(profile)
                     else
                       profiles = kase["profile_refs"].map { |ref| profile_doc["profiles"].fetch(ref) }
                       Precono.validate_with_registry(kase["target"], kase["input"], profiles,
                                                      strict: kase["strict"] == true)
                     end
        pairs = error_pairs(violations)
        kase["errors"].each do |expected|
          expect(pairs).to include([expected["pointer"], expected["keyword"]])
        end
        expect(pairs).to be_empty if kase["errors"].empty?
      end
    end
  end

  describe "projection vectors" do
    vectors["projections"]["cases"].each do |kase|
      it "projects #{kase['id']}" do
        documents = kase["documents"] || {}
        actual = case kase["target"]
                 when "sarif" then Precono.to_sarif(kase["input"])
                 when "lsp" then Precono.to_lsp(kase["input"], documents)
                 when "lsp_code_actions" then Precono.to_lsp_code_actions(kase["input"], documents)
                 when "otlp" then Precono.to_otlp(kase["input"])
                 else raise ArgumentError, "unknown projection target: #{kase['target']}"
                 end
        expect(actual).to eq(kase["output"])
      end
    end
  end

  describe "derived vectors" do
    vectors["derived"]["cases"].each do |kase|
      it "computes #{kase['id']}" do
        case kase["operation"]
        when "content_key"
          expect(Precono.content_key(kase["input"], kase["input_digest"])).to eq(kase["output"])
        when "filter_by_artifacts"
          result = Precono.filter_by_artifacts(kase["input"], kase["artifacts"])
          expect(result.map(&:to_h)).to eq(kase["output"])
        when "baseline_diff"
          baseline = Precono::Baseline.from_json(JSON.generate(kase["baseline"]))
          expect(baseline.diff(kase["input"], kase["input_digest"])).to eq(kase["output"])
        when "baseline_update"
          baseline = if kase["baseline"]
                       Precono::Baseline.from_json(JSON.generate(kase["baseline"]))
                     else
                       Precono::Baseline.empty
                     end
          expect(baseline.update(kase["input"], kase["input_digest"]).to_h).to eq(kase["output"])
        when "escalate_multiplicity"
          result = Precono.escalate_multiplicity(kase["input"], kase["input_digest"])
          expect(result.map(&:to_h)).to eq(kase["output"])
        when "profile_digest"
          expect(Precono.profile_digest(kase["input"])).to eq(kase["output"])
        when "attestation"
          statement = Precono.attestation(kase["input"], tool: kase["tool"],
                                                        input_digest: kase["input_digest"])
          expect(statement).to eq(kase["output"])
        when "resolve_code"
          registry = Precono::Registry.new(kase["profiles"])
          expect(registry.resolve_code(kase["code"])).to eq(kase["output"])
        when "describe_profile"
          expect(Precono.describe_profile(kase["input"])).to eq(kase["output"])
        else
          raise ArgumentError, "unknown derived operation: #{kase['operation']}"
        end
      end
    end
  end

  describe "policy vectors" do
    vectors["policy"]["cases"].each do |kase|
      it "evaluates #{kase['id']}" do
        actual = case kase["operation"]
                 when "evaluate_policy"
                   Precono.evaluate_policy(kase["policy"], kase["message"], kase["now"])
                 when "apply_policy"
                   Precono.apply_policy(kase["policy"], kase["messages"], kase["now"])
                 else
                   raise ArgumentError, "unknown policy operation: #{kase['operation']}"
                 end
        expect(actual).to eq(kase["output"])
      end
    end
  end

  describe "stream vectors" do
    vectors["stream"]["cases"].each do |kase|
      it "handles #{kase['id']}" do
        case kase["operation"]
        when "encode_stream"
          options = kase["options"] || {}
          actual = Precono.encode_stream(
            kase["input"],
            process: options["process"],
            correlation_id: options["correlation_id"],
            timestamp: options["timestamp"],
            start_seq: options.fetch("start_seq", 0)
          )
          expect(actual).to eq(kase["output"])
        when "decode_stream"
          expect(Precono.decode_stream(kase["input"]).map(&:to_h)).to eq(kase["output"])
        when "sink_from_env"
          expect(Precono.sink_from_env(kase["env"])).to eq(kase["output"])
        when "correlation_id_from_env"
          expect(Precono.correlation_id_from_env(kase["env"])).to eq(kase["output"])
        else
          raise ArgumentError, "unknown stream operation: #{kase['operation']}"
        end
      end
    end
  end

  describe "federation vectors" do
    vectors["federation"]["cases"].each do |kase|
      it "handles #{kase['id']}" do
        actual = case kase["operation"]
                 when "negotiate_schema"
                   Precono.negotiate_schema(kase["offered"], kase["supported"])
                 when "profile_trust"
                   Precono.profile_trust(kase["profile"], kase["trusted_keys"], kase["revoked_keyids"])
                 else
                   raise ArgumentError, "unknown federation operation: #{kase['operation']}"
                 end
        expect(actual).to eq(kase["output"])
      end
    end
  end

  describe "fix applier vectors" do
    vectors["fixes"]["cases"].each do |kase|
      it "applies #{kase['id']}" do
        result = Precono.apply_fixes(kase["sources"], kase["diagnostics"], kase["unsafe"] == true)
        expect(result).to eq(kase["output"])
      end
    end
  end

  describe "agent context vectors" do
    vectors["agent"]["cases"].each do |kase|
      it "renders #{kase['id']}" do
        expect(Precono.to_agent_context(kase["diagnostics"], kase["budget"])).to eq(kase["output"])
      end
    end
  end

  describe "migration vectors" do
    vectors["migrate"]["cases"].each do |kase|
      it "migrates #{kase['id']}" do
        original = JSON.parse(JSON.generate(kase["input"]))
        expect(Precono.migrate(kase["input"])).to eq(kase["output"])
        expect(kase["input"]).to eq(original)
      end
    end
  end

  describe "CI output vectors" do
    vectors["ci_outputs"]["cases"].each do |kase|
      it "renders #{kase['id']}" do
        actual = case kase["operation"]
                 when "github_annotations" then Precono.to_github_annotations(kase["diagnostics"])
                 when "junit" then Precono.to_junit(kase["diagnostics"])
                 when "checkstyle" then Precono.to_checkstyle(kase["diagnostics"])
                 when "codeclimate" then Precono.to_codeclimate(kase["diagnostics"])
                 else
                   raise ArgumentError, "unknown CI output operation: #{kase['operation']}"
                 end
        expect(actual).to eq(kase["output"])
      end
    end
  end

  describe "SARIF import vectors" do
    vectors["sarif_import"]["cases"].each do |kase|
      it "imports #{kase['id']}" do
        original = JSON.parse(JSON.generate(kase["input"]))
        expect(Precono.from_sarif(kase["input"])).to eq(kase["output"])
        expect(kase["input"]).to eq(original)
      end
    end
  end
end
