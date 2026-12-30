# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe Precono::SarifImport do
  def sarif_log(results, driver: { "name" => "linter" }, rules: nil)
    driver = driver.merge("rules" => rules) if rules
    {
      "version" => "2.1.0",
      "runs" => [
        {
          "tool" => { "driver" => driver },
          "results" => results
        }
      ]
    }
  end

  it "ingests a basic SARIF log without mutating the input" do
    input = sarif_log(
      [
        {
          "ruleId" => "no-unused-vars",
          "level" => "error",
          "message" => { "text" => "Unused variable." },
          "locations" => [
            {
              "physicalLocation" => {
                "artifactLocation" => { "uri" => "src/a.js" },
                "region" => { "startLine" => 3, "startColumn" => 5 }
              }
            }
          ]
        }
      ]
    )
    snapshot = JSON.parse(JSON.generate(input))

    expect(Precono.from_sarif(input)).to eq(
      "schema_version" => "0.3.0",
      "diagnostics" => [
        {
          "code" => "NO_UNUSED_VARS",
          "severity" => "error",
          "message" => "Unused variable.",
          "source" => "linter",
          "location" => {
            "artifact" => "src/a.js",
            "range" => {
              "start" => { "line" => 3, "column" => 5 },
              "end" => { "line" => 3, "column" => 5 }
            }
          },
          "metadata" => { "sarif_rule_id" => "no-unused-vars" }
        }
      ]
    )
    expect(input).to eq(snapshot)
  end

  it "returns an empty payload for malformed logs and runs" do
    expect(Precono.from_sarif(nil)).to eq("schema_version" => "0.3.0", "diagnostics" => [])
    expect(Precono.from_sarif("not a log")).to eq("schema_version" => "0.3.0", "diagnostics" => [])
    expect(Precono.from_sarif([1, {}, { "runs" => "no" }, { "runs" => [3, { "results" => {} }] }]))
      .to eq("schema_version" => "0.3.0", "diagnostics" => [])
  end

  it "collapses non-alphanumeric runs and prefixes identifiers that need it" do
    log = sarif_log(
      [
        { "ruleId" => "__my--rule!!", "level" => "note" },
        { "ruleId" => "___", "level" => "warning" },
        { "ruleId" => "É_X" },
        { "ruleId" => "X" }
      ],
      driver: { "name" => "  C/C++ Tidy  " }
    )

    diagnostics = Precono.from_sarif(log)["diagnostics"]
    expect(diagnostics.map { |item| item["code"] }).to eq(%w[MY_RULE SARIF_UNKNOWN X X])
    expect(diagnostics.map { |item| item["source"] }.uniq).to eq(["c_c_tidy"])
    expect(diagnostics.first["metadata"]).to eq("sarif_rule_id" => "__my--rule!!")
    expect(diagnostics[2]["metadata"]).to eq("sarif_rule_id" => "É_X")
    expect(diagnostics.last).not_to have_key("metadata")
  end

  it "resolves rules by index only when ruleId does not match" do
    rules = [
      { "id" => "R1", "defaultConfiguration" => { "level" => "error" } },
      { "id" => "R2", "defaultConfiguration" => { "level" => "note" } },
      42
    ]
    results = [
      { "ruleId" => "unknown-rule", "ruleIndex" => 1 },
      { "ruleIndex" => 1, "level" => 7 },
      { "ruleIndex" => -1 },
      { "ruleIndex" => 3 },
      { "ruleIndex" => 2 }
    ]

    diagnostics = Precono.from_sarif(sarif_log(results, rules: rules))["diagnostics"]
    expect(diagnostics.map { |item| [item["code"], item["severity"], item["message"]] }).to eq(
      [
        ["UNKNOWN_RULE", "info", "UNKNOWN_RULE"],
        ["R2", "info", "R2"],
        ["SARIF_UNKNOWN", "warning", "SARIF_UNKNOWN"],
        ["SARIF_UNKNOWN", "warning", "SARIF_UNKNOWN"],
        ["SARIF_UNKNOWN", "warning", "SARIF_UNKNOWN"]
      ]
    )
    expect(diagnostics.first["metadata"]).to eq("sarif_rule_id" => "unknown-rule")
    expect(diagnostics[1]).not_to have_key("metadata")
  end

  it "applies range end-column rules and ignores non-positive integers" do
    results = [
      {
        "ruleId" => "R1",
        "locations" => [
          {
            "physicalLocation" => {
              "artifactLocation" => { "uri" => "" },
              "region" => { "startLine" => 2, "startColumn" => 4, "endColumn" => 9 }
            }
          }
        ]
      },
      {
        "ruleId" => "R2",
        "locations" => [
          {
            "physicalLocation" => {
              "artifactLocation" => { "uri" => "" },
              "region" => { "startLine" => 0, "startColumn" => 4 }
            }
          }
        ]
      },
      {
        "ruleId" => "R3",
        "locations" => [
          {
            "physicalLocation" => {
              "artifactLocation" => { "uri" => "a.rs" },
              "region" => { "startLine" => 2, "startColumn" => 0 }
            }
          }
        ]
      }
    ]

    diagnostics = Precono.from_sarif(sarif_log(results))["diagnostics"]
    expect(diagnostics[0]["location"]).to eq(
      "range" => {
        "start" => { "line" => 2, "column" => 4 },
        "end" => { "line" => 2, "column" => 9 }
      }
    )
    expect(diagnostics[0]["location"]).not_to have_key("artifact")
    expect(diagnostics[1]).not_to have_key("location")
    expect(diagnostics[2]["location"]).to eq(
      "artifact" => "a.rs",
      "range" => { "start" => { "line" => 2 }, "end" => { "line" => 2 } }
    )
  end

  it "maps fixes with markdown rationale and skips invalid edits" do
    log = sarif_log(
      [
        {
          "ruleId" => "R1",
          "fixes" => [
            {
              "description" => { "text" => "", "markdown" => "**fix**" },
              "artifactChanges" => [
                "not a change",
                {
                  "artifactLocation" => { "uri" => "src/a.js" },
                  "replacements" => [
                    { "deletedRegion" => { "startLine" => 1 }, "insertedContent" => { "text" => "" } },
                    { "deletedRegion" => { "startLine" => 0 }, "insertedContent" => { "text" => "x" } }
                  ]
                }
              ]
            }
          ]
        },
        {
          "ruleId" => "R2",
          "fixes" => [
            { "artifactChanges" => [] },
            {
              "artifactChanges" => [
                {
                  "artifactLocation" => { "uri" => "src/a.js" },
                  "replacements" => [{ "deletedRegion" => { "startLine" => 1 } }]
                }
              ]
            }
          ]
        }
      ]
    )

    diagnostics = Precono.from_sarif(log)["diagnostics"]
    expect(diagnostics[0]["fix"]).to eq(
      "applicability" => "unsafe",
      "rationale" => "**fix**",
      "edits" => [
        {
          "location" => {
            "artifact" => "src/a.js",
            "range" => {
              "start" => { "line" => 1 },
              "end" => { "line" => 1 }
            }
          }
        }
      ]
    )
    expect(diagnostics[1]).not_to have_key("fix")
  end

  it "maps related locations using message and location fallbacks" do
    log = sarif_log(
      [
        {
          "ruleId" => "R1",
          "relatedLocations" => [
            { "message" => { "text" => "", "markdown" => "**m**" } },
            {
              "physicalLocation" => {
                "artifactLocation" => { "uri" => "b.js" },
                "region" => { "startLine" => 2 }
              }
            },
            { "message" => { "text" => "only message" } },
            {}
          ]
        }
      ]
    )

    expect(Precono.from_sarif(log)["diagnostics"].first["related"]).to eq(
      [
        { "code" => "R1", "message" => "**m**" },
        {
          "code" => "R1",
          "location" => {
            "artifact" => "b.js",
            "range" => { "start" => { "line" => 2 }, "end" => { "line" => 2 } }
          }
        },
        { "code" => "R1", "message" => "only message" }
      ]
    )
  end

  it "marks non-empty suppressions and ignores non-array suppressions" do
    results = [
      { "ruleId" => "R1", "suppressions" => [{ "kind" => "external" }] },
      { "ruleId" => "R2", "suppressions" => "none" }
    ]

    diagnostics = Precono.from_sarif(sarif_log(results))["diagnostics"]
    expect(diagnostics[0]["status"]).to eq("suppressed")
    expect(diagnostics[1]).not_to have_key("status")
  end
end
