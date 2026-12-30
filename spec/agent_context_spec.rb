# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe Precono::AgentContext do
  def diagnostic(overrides = {})
    {
      "schema_version" => "0.3.0",
      "severity" => "error",
      "message" => "Bad token",
      "source" => "acme",
      "code" => "ACME_PARSE_ERROR"
    }.merge(overrides)
  end

  it "accepts Diagnostic models and payload hashes" do
    model = Precono::Diagnostic.from_hash(diagnostic)
    expected = "precono diagnostics: 1 of 1\n- [error] ACME_PARSE_ERROR: Bad token\n"

    expect(Precono.to_agent_context([model])).to eq(expected)
    expect(Precono.to_agent_context({ "diagnostics" => [diagnostic] })).to eq(expected)
  end

  it "replaces CR and LF in the message with spaces" do
    output = Precono.to_agent_context([diagnostic("message" => "a\r\nb\nc")])
    expect(output).to eq("precono diagnostics: 1 of 1\n- [error] ACME_PARSE_ERROR: a  b c\n")
  end

  it "renders location variants and fix lines" do
    diagnostics = [
      diagnostic(
        "message" => "line only",
        "location" => { "artifact" => "a.adoc", "range" => { "start" => { "line" => 3 }, "end" => { "line" => 3 } } },
        "fix" => { "applicability" => "safe", "edits" => [], "rationale" => "" }
      ),
      diagnostic(
        "severity" => "hint",
        "message" => "offset and unknown artifact",
        "location" => { "range" => { "start" => { "offset" => 4 }, "end" => { "offset" => 5 } } }
      ),
      diagnostic(
        "severity" => "info",
        "message" => "empty artifact",
        "location" => { "artifact" => "", "range" => { "start" => { "line" => 2, "column" => 7 }, "end" => { "line" => 2, "column" => 8 } } },
        "fix" => { "applicability" => "manual", "edits" => [] }
      ),
      diagnostic(
        "message" => "renders a rationale when present",
        "fix" => { "applicability" => "safe", "edits" => [], "rationale" => "Replace it" }
      )
    ]
    expect(Precono.to_agent_context(diagnostics)).to eq(<<~TEXT)
      precono diagnostics: 4 of 4
      - [error] ACME_PARSE_ERROR: line only
        at a.adoc:3
        fix(safe)
      - [hint] ACME_PARSE_ERROR: offset and unknown artifact
        at <unknown>+4
      - [info] ACME_PARSE_ERROR: empty artifact
        at <unknown>:2:7
        fix(manual)
      - [error] ACME_PARSE_ERROR: renders a rationale when present
        fix(safe): Replace it
    TEXT
  end

  it "truncates at the largest budget-fitting prefix" do
    diagnostics = [
      diagnostic("message" => "first"),
      diagnostic("message" => "second", "severity" => "warning")
    ]
    all = Precono.to_agent_context(diagnostics)
    rendered_one = "precono diagnostics: 1 of 2\n- [error] ACME_PARSE_ERROR: first\n"
    first_tokens = (rendered_one.each_char.count + 3) / 4

    expect(Precono.to_agent_context(diagnostics, first_tokens)).to eq(rendered_one)
    expect(Precono.to_agent_context(diagnostics, first_tokens - 1))
      .to eq("precono diagnostics: 0 of 2\n")
    expect(Precono.to_agent_context(diagnostics, 0)).to eq("precono diagnostics: 0 of 2\n")
    expect(Precono.to_agent_context(diagnostics, nil)).to eq(all)
  end

  it "renders the header for empty input and tiny budgets" do
    expect(Precono.to_agent_context([], 0)).to eq("precono diagnostics: 0 of 0\n")
    expect(Precono.to_agent_context([diagnostic], 1)).to eq("precono diagnostics: 0 of 1\n")
  end
end
