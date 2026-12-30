# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe Precono::FixApplier do
  def diagnostic_with_fix(applicability: "safe", edits: nil, code: "ACME_FIX")
    {
      "schema_version" => "0.3.0",
      "severity" => "error",
      "message" => "m",
      "source" => "acme",
      "code" => code,
      "fix" => {
        "applicability" => applicability,
        "edits" => edits || [
          {
            "location" => {
              "artifact" => "a.txt",
              "range" => { "start" => { "offset" => 0 }, "end" => { "offset" => 5 } }
            },
            "replacement" => "X"
          }
        ]
      }
    }
  end

  it "accepts Diagnostic models as well as hashes" do
    model = Precono::Diagnostic.from_hash(diagnostic_with_fix)
    result = Precono.apply_fixes({ "a.txt" => "hello world" }, [model])

    expect(result.keys).to eq(%w[sources applied skipped])
    expect(result).to eq(
      "sources" => { "a.txt" => "X world" }, "applied" => 1, "skipped" => 0
    )
  end

  it "does not mutate the input sources hash" do
    sources = { "a.txt" => "hello world" }
    Precono.apply_fixes(sources, [diagnostic_with_fix])
    expect(sources).to eq("a.txt" => "hello world")
  end

  it "counts Unicode scalar values for offsets and supports insertions and deletions" do
    sources = { "a.txt" => "héllo 😀 world" }
    replace = {
      "location" => {
        "artifact" => "a.txt",
        "range" => { "start" => { "offset" => 6 }, "end" => { "offset" => 8 } }
      },
      "replacement" => "X"
    }
    insert = {
      "location" => {
        "artifact" => "a.txt",
        "range" => { "start" => { "offset" => 0 }, "end" => { "offset" => 0 } }
      },
      "replacement" => ">"
    }
    delete = {
      "location" => {
        "artifact" => "a.txt",
        "range" => { "start" => { "offset" => 10 }, "end" => { "offset" => 11 } }
      }
    }
    result = Precono.apply_fixes(
      sources,
      [diagnostic_with_fix(edits: [replace, insert, delete])]
    )

    expect(result["sources"]["a.txt"]).to eq(">héllo Xwold")
    expect(result["applied"]).to eq(3)
    expect(result["skipped"]).to eq(0)
  end

  it "counts skipped edits for manual, unsafe, unknown artifact, unsupported range, out-of-range and conflicts" do
    sources = { "a.txt" => "hello world" }
    diagnostics = [
      diagnostic_with_fix(applicability: "manual"),
      diagnostic_with_fix(applicability: "unsafe"),
      diagnostic_with_fix(edits: [{
        "location" => {
          "artifact" => "missing.txt",
          "range" => { "start" => { "offset" => 0 }, "end" => { "offset" => 1 } }
        },
        "replacement" => "X"
      }]),
      diagnostic_with_fix(edits: [{
        "location" => {
          "artifact" => "a.txt",
          "range" => {
            "start" => { "line" => 1, "column" => 1 },
            "end" => { "line" => 1, "column" => 2 }
          }
        },
        "replacement" => "X"
      }]),
      diagnostic_with_fix(edits: [{
        "location" => {
          "artifact" => "a.txt",
          "range" => { "start" => { "offset" => 0 }, "end" => { "offset" => 99 } }
        },
        "replacement" => "X"
      }]),
      diagnostic_with_fix(edits: [
        {
          "location" => {
            "artifact" => "a.txt",
            "range" => { "start" => { "offset" => 0 }, "end" => { "offset" => 5 } }
          },
          "replacement" => "X"
        },
        {
          "location" => {
            "artifact" => "a.txt",
            "range" => { "start" => { "offset" => 0 }, "end" => { "offset" => 2 } }
          },
          "replacement" => "Y"
        }
      ])
    ]

    result = Precono.apply_fixes(sources, diagnostics)
    expect(result["sources"]["a.txt"]).to eq("X world")
    expect(result["applied"]).to eq(1)
    expect(result["skipped"]).to eq(6)
  end

  it "ignores diagnostics without a fix or with empty edits" do
    no_fix = diagnostic_with_fix.reject { |key, _| key == "fix" }
    empty_fix = diagnostic_with_fix(edits: [])
    result = Precono.apply_fixes({ "a.txt" => "hello world" }, [no_fix, empty_fix])

    expect(result).to eq(
      "sources" => { "a.txt" => "hello world" }, "applied" => 0, "skipped" => 0
    )
  end

  it "accepts a Diagnostics payload hash" do
    payload = { "diagnostics" => [diagnostic_with_fix] }
    result = Precono.apply_fixes({ "a.txt" => "hello world" }, payload)
    expect(result["sources"]["a.txt"]).to eq("X world")
  end
end
