# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe "Export projections" do
  let(:range_location) do
    {
      "artifact" => "file:///work/doc.adoc",
      "range" => {
        "start" => { "offset" => 0, "line" => 10, "column" => 2 },
        "end" => { "offset" => 4, "line" => 10, "column" => 6 }
      }
    }
  end

  let(:diagnostic_with_fix) do
    Precono::Diagnostic.from_hash(
      "code" => "ACME_PARSE_ERROR",
      "severity" => "error",
      "message" => "Unexpected token",
      "source" => "acme",
      "location" => range_location,
      "fix" => {
        "applicability" => "safe",
        "edits" => [
          {
            "location" => {
              "artifact" => "file:///work/doc.adoc",
              "range" => {
                "start" => { "line" => 10, "column" => 2 },
                "end" => { "line" => 10, "column" => 6 }
              }
            },
            "replacement" => "<<"
          }
        ]
      }
    )
  end

  describe ".Precono.to_sarif" do
    it "emits distinct rules in first-appearance order and maps severity levels" do
      info = Precono::Diagnostic.from_hash(
        "code" => "ACME_NOTICE", "severity" => "info", "message" => "Notice", "source" => "acme"
      )
      hint = Precono::Diagnostic.from_hash(
        "code" => "ACME_HINT", "severity" => "hint", "message" => "Hint", "source" => "acme"
      )
      collection = Precono::Diagnostics.new(diagnostics: [diagnostic_with_fix, info, hint, info])
      sarif = Precono.to_sarif(collection)

      rules = sarif["runs"].first["tool"]["driver"]["rules"]
      expect(rules.map { |rule| rule["id"] }).to eq(%w[ACME_PARSE_ERROR ACME_NOTICE ACME_HINT])
      expect(sarif["runs"].first["results"].map { |result| result["level"] })
        .to eq(%w[error note note note])
    end

    it "falls back to the diagnostic artifact when an edit has none" do
      diagnostic = Precono::Diagnostic.from_hash(
        "code" => "ACME_PARSE_ERROR",
        "severity" => "error",
        "message" => "Unexpected token",
        "source" => "acme",
        "location" => range_location,
        "fix" => {
          "applicability" => "unsafe",
          "edits" => [
            {
              "location" => {
                "range" => { "start" => { "line" => 10, "column" => 2 },
                             "end" => { "line" => 10, "column" => 6 } }
              }
            }
          ]
        }
      )
      result = Precono.to_sarif(diagnostic)["runs"].first["results"].first
      changes = result["fixes"].first["artifactChanges"]
      expect(changes.length).to eq(1)
      expect(changes.first["artifactLocation"]).to eq("uri" => "file:///work/doc.adoc")
      expect(changes.first["replacements"].first).to eq(
        "insertedContent" => { "text" => "" },
        "deletedRegion" => { "startLine" => 10, "startColumn" => 2,
                             "endLine" => 10, "endColumn" => 6 }
      )
    end

    it "omits fixes when no edit has a resolvable artifact" do
      diagnostic = Precono::Diagnostic.from_hash(
        "code" => "ACME_PARSE_ERROR",
        "severity" => "error",
        "message" => "Unexpected token",
        "source" => "acme",
        "fix" => {
          "applicability" => "manual",
          "edits" => [{ "location" => { "pointer" => "clause-5" } }]
        }
      )
      result = Precono.to_sarif(diagnostic)["runs"].first["results"].first
      expect(result).not_to have_key("fixes")
      expect(result).not_to have_key("locations")
    end
  end

  describe ".Precono.to_lsp" do
    it "converts offsets over LF-normalised text into UTF-16 code units" do
      diagnostic = Precono::Diagnostic.from_hash(
        "code" => "ACME_UNI",
        "severity" => "warning",
        "message" => "Astral column",
        "source" => "acme",
        "location" => {
          "artifact" => "file:///work/crlf.adoc",
          "range" => { "start" => { "offset" => 2 }, "end" => { "offset" => 5 } }
        }
      )
      documents = { "file:///work/crlf.adoc" => "a😀b\r\ncd" }
      result = Precono.to_lsp(diagnostic, documents)
      expect(result).to eq(
        [{
          "range" => {
            "start" => { "line" => 0, "character" => 3 },
            "end" => { "line" => 1, "character" => 1 }
          },
          "severity" => 2,
          "code" => "ACME_UNI",
          "source" => "acme",
          "message" => "Astral column"
        }]
      )
    end

    it "falls back to 1-based line and column without document text" do
      result = Precono.to_lsp(diagnostic_with_fix)
      expect(result.first["range"]).to eq(
        "start" => { "line" => 9, "character" => 1 },
        "end" => { "line" => 9, "character" => 5 }
      )
    end

    it "omits diagnostics without a location range" do
      diagnostic = Precono::Diagnostic.from_hash(
        "code" => "ACME_NOTICE", "severity" => "info", "message" => "Notice", "source" => "acme"
      )
      expect(Precono.to_lsp(diagnostic)).to eq([])
    end
  end

  describe ".Precono.to_lsp_code_actions" do
    it "groups edits by artifact in first-appearance order and skips incomplete edits" do
      diagnostic = Precono::Diagnostic.from_hash(
        "code" => "ACME_PARSE_ERROR",
        "severity" => "error",
        "message" => "Unexpected token",
        "source" => "acme",
        "fix" => {
          "applicability" => "safe",
          "edits" => [
            {
              "location" => {
                "artifact" => "file:///work/b.adoc",
                "range" => { "start" => { "line" => 2, "column" => 1 },
                             "end" => { "line" => 2, "column" => 2 } }
              },
              "replacement" => "B"
            },
            {
              "location" => { "artifact" => "file:///work/b.adoc" }
            },
            {
              "location" => {
                "artifact" => "file:///work/a.adoc",
                "range" => { "start" => { "line" => 1, "column" => 1 },
                             "end" => { "line" => 1, "column" => 2 } }
              }
            }
          ]
        }
      )
      actions = Precono.to_lsp_code_actions(diagnostic)
      expect(actions.length).to eq(1)
      changes = actions.first["edit"]["changes"]
      expect(changes.keys).to eq(["file:///work/b.adoc", "file:///work/a.adoc"])
      expect(changes["file:///work/b.adoc"]).to eq(
        [{ "range" => { "start" => { "line" => 1, "character" => 0 },
                        "end" => { "line" => 1, "character" => 1 } },
           "newText" => "B" }]
      )
      expect(changes["file:///work/a.adoc"].first["newText"]).to eq("")
    end
  end

  describe ".Precono.to_otlp" do
    it "maps severities and emits attributes in fixed order" do
      collection = Precono::Diagnostics.new(diagnostics: [diagnostic_with_fix])
      otlp = Precono.to_otlp(collection)
      record = otlp["resourceLogs"].first["scopeLogs"].first["logRecords"].first

      expect(record["severityNumber"]).to eq(17)
      expect(record["severityText"]).to eq("ERROR")
      expect(record["body"]).to eq("stringValue" => "Unexpected token")
      expect(record["attributes"].map { |attribute| attribute["key"] }).to eq(
        %w[
          precono.code precono.severity precono.source
          precono.location.artifact
          precono.location.range.start.offset
          precono.location.range.start.line
          precono.location.range.start.column
          precono.location.range.end.offset
          precono.location.range.end.line
          precono.location.range.end.column
        ]
      )
      expect(record["attributes"][4]).to eq(
        "key" => "precono.location.range.start.offset", "value" => { "intValue" => "0" }
      )
    end
  end
end
