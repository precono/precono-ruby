# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe "Policy grammar and evaluation" do
  let(:diagnostic) do
    {
      "schema_version" => "0.3.0",
      "code" => "ACME_OTHER",
      "severity" => "info",
      "message" => "Other",
      "source" => "acme"
    }
  end

  describe "parse_filter" do
    it "parses selector=level rules" do
      rules = Precono.parse_filter("relaton.*=warn, metanorma.compile=debug")
      expect(rules.map { |rule| [rule.selector.to_s, rule.level] })
        .to eq([["relaton.*", "warn"], ["metanorma.compile", "debug"]])
      expect(rules.first.selector.segment_count).to eq(2)
    end

    it "rejects invalid selectors, levels and syntax" do
      ["", "acme", "acme=verbose", "1bad=warn", "acme=warn,", "acme..t=warn", "acme=warn=error"].each do |expr|
        expect { Precono.parse_filter(expr) }.to raise_error(Precono::ValidationError) do |error|
          expect(error.violations.map { |v| [v.pointer, v.keyword] }).to eq([["/filter", "pattern"]])
        end
      end
    end
  end

  describe "parse_routing" do
    it "parses selector=>sink rules" do
      rules = Precono.parse_routing("metanorma.validate=>sarif://,*=>otlp://")
      expect(rules.map { |rule| [rule.selector.to_s, rule.sink] })
        .to eq([["metanorma.validate", "sarif://"], ["*", "otlp://"]])
    end

    it "accepts sink suffixes" do
      rule = Precono.parse_routing("acme=>unix:///tmp/precono.sock").first
      expect(rule.sink).to eq("unix:///tmp/precono.sock")
    end

    it "rejects malformed routing rules" do
      ["", "acme", "acme=sarif://", "acme=>SARIF://", "acme=>sarif", "acme=>sarif://,"].each do |expr|
        expect { Precono.parse_routing(expr) }.to raise_error(Precono::ValidationError) do |error|
          expect(error.violations.map { |v| [v.pointer, v.keyword] }).to eq([["/routing", "pattern"]])
        end
      end
    end
  end

  describe "parse_policy" do
    it "defaults schema_version and normalises the policy" do
      policy = Precono.parse_policy({ "filter" => "*=warn" })
      expect(policy.schema_version).to eq("0.3.0")
      expect(policy).to be_frozen
      expect(policy.to_h).to eq("schema_version" => "0.3.0", "filter" => "*=warn")
      expect(policy.filter_rules.length).to eq(1)
    end

    it "validates the policy schema and grammar" do
      expect { Precono.parse_policy({ "unknown" => 1 }) }.to raise_error(Precono::ValidationError)
      expect { Precono.parse_policy({ "filter" => "acme=verbose" }) }
        .to raise_error(Precono::ValidationError) do |error|
          expect(error.violations.first.pointer).to eq("/filter")
        end
      expect { Precono.parse_policy({ "escalations" => [{ "selector" => "bad..sel", "severity" => "error" }] }) }
        .to raise_error(Precono::ValidationError) do |error|
          expect(error.violations.first.pointer).to eq("/escalations/0/selector")
        end
    end

    it "accepts a Policy instance in evaluation" do
      policy = Precono.parse_policy({ "filter" => "acme=warn" })
      decision = Precono.evaluate_policy(policy, diagnostic, "2026-12-29T00:00:00Z")
      expect(decision).to eq("emit" => false, "sinks" => [], "severity" => "info", "reason" => "filter")
      expect(policy.evaluate(diagnostic, "2026-12-29T00:00:00Z")).to eq(decision)
    end
  end

  describe "evaluate_policy" do
    it "matches selectors against candidate names with most-specific-wins" do
      policy = {
        "schema_version" => "0.3.0",
        "routing" => "acme=>text://,ACME_OTHER=>jsonl://"
      }
      decision = Precono.evaluate_policy(policy, diagnostic, "2026-12-29T00:00:00Z")
      expect(decision["sinks"]).to eq(["jsonl://"])
    end

    it "matches LogEvent channels against the channel and its first segment" do
      policy = { "schema_version" => "0.3.0", "filter" => "acme=warn" }
      event = {
        "schema_version" => "0.3.0",
        "timestamp" => "2026-12-29T02:00:00Z",
        "channel" => "acme.compile",
        "level" => "debug",
        "message" => "Compiled"
      }
      decision = Precono.evaluate_policy(policy, event, "2026-12-29T00:00:00Z")
      expect(decision).to eq("emit" => false, "sinks" => [], "severity" => nil, "reason" => "filter")
    end

    it "escalates before filtering and never demotes" do
      policy = Precono.parse_policy(
        "filter" => "acme=warn",
        "escalations" => [
          { "selector" => "acme", "severity" => "error" },
          { "selector" => "ACME_OTHER", "severity" => "warning" }
        ]
      )
      decision = Precono.evaluate_policy(policy, diagnostic, "2026-12-29T00:00:00Z")
      expect(decision).to eq("emit" => true, "sinks" => [], "severity" => "warning", "reason" => nil)
    end

    it "evaluates suppression expiry as instants" do
      policy = {
        "schema_version" => "0.3.0",
        "suppressions" => [
          { "selector" => "ACME_OTHER", "owner" => "ronald", "expires" => "2027-01-01T08:00:00+08:00" }
        ]
      }
      active = Precono.evaluate_policy(policy, diagnostic, "2026-12-31T23:59:59Z")
      expired = Precono.evaluate_policy(policy, diagnostic, "2027-01-01T00:00:01Z")
      expect(active["reason"]).to eq("suppression")
      expect(expired["reason"]).to be_nil
    end

    it "samples deterministically over the canonical message JSON" do
      policy = { "schema_version" => "0.3.0", "sampling" => { "rate" => 0.5 } }
      first = Precono.evaluate_policy(policy, diagnostic, "2026-12-29T00:00:00Z")
      second = Precono.evaluate_policy(policy, diagnostic, "2026-12-29T00:00:00Z")
      expect(first).to eq(second)
    end

    it "accepts model messages" do
      model = Precono::Diagnostic.from_hash(diagnostic)
      policy = { "schema_version" => "0.3.0", "filter" => "acme=warn" }
      decision = Precono.evaluate_policy(policy, model, "2026-12-29T00:00:00Z")
      expect(decision["reason"]).to eq("filter")
      expect(decision["severity"]).to eq("info")
    end
  end

  describe "apply_policy" do
    it "applies the budget to otherwise-emitting messages" do
      policy = { "schema_version" => "0.3.0", "budget" => { "max" => 1 } }
      messages = [diagnostic, diagnostic.merge("message" => "Second")]
      decisions = Precono.apply_policy(policy, messages, "2026-12-29T00:00:00Z")

      expect(decisions.map { |decision| decision["emit"] }).to eq([true, false])
      expect(decisions.last["reason"]).to eq("budget")
    end

    it "does not count filtered messages against the budget" do
      policy = { "schema_version" => "0.3.0", "filter" => "acme=warn", "budget" => { "max" => 1 } }
      warning = diagnostic.merge("severity" => "warning")
      decisions = Precono.apply_policy(policy, [diagnostic, warning], "2026-12-29T00:00:00Z")
      expect(decisions.map { |decision| decision["emit"] }).to eq([false, true])
    end
  end
end
