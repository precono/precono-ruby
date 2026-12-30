# frozen_string_literal: true

require_relative "spec_helper"

RSpec.describe Precono::CIOutputs do
  def diagnostic(overrides = {})
    {
      "schema_version" => "0.3.0",
      "severity" => "error",
      "message" => "Bad token",
      "source" => "acme",
      "code" => "ACME_PARSE_ERROR"
    }.merge(overrides)
  end

  describe "to_github_annotations" do
    it "escapes messages and property values" do
      diag = diagnostic(
        "severity" => "hint",
        "code" => "ACME_HINT",
        "message" => "50% a:b,c\r\nd",
        "location" => {
          "artifact" => "dir/a:b,c.txt",
          "range" => { "start" => { "line" => 3, "column" => 4 }, "end" => { "line" => 3, "column" => 5 } }
        }
      )
      expect(Precono.to_github_annotations([diag])).to eq(
        "::notice file=dir/a%3Ab%2Cc.txt,line=3,col=4,title=ACME_HINT::" \
        "50%25 a:b,c%0D%0Ad\n"
      )
    end

    it "accepts Diagnostic models and returns an empty string for empty input" do
      model = Precono::Diagnostic.from_hash(diagnostic)
      expect(Precono.to_github_annotations([model]))
        .to eq("::error title=ACME_PARSE_ERROR::Bad token\n")
      expect(Precono.to_github_annotations([])).to eq("")
    end
  end

  describe "to_junit" do
    it "escapes XML and falls back to precono when there is no artifact" do
      diag = diagnostic("message" => %(a & b < c > d "e" 'f'))
      output = Precono.to_junit([diag])
      expect(output).to include(
        %(classname="precono" name="ACME_PARSE_ERROR">),
        %(message="a &amp; b &lt; c &gt; d &quot;e&quot; &apos;f&apos;")
      )
    end

    it "renders artifact:line:column locations and offset-only artifacts" do
      with_range = diagnostic(
        "location" => {
          "artifact" => "a.adoc",
          "range" => { "start" => { "line" => 2, "column" => 5 }, "end" => { "line" => 2, "column" => 6 } }
        }
      )
      with_offset = diagnostic(
        "location" => {
          "artifact" => "b.adoc",
          "range" => { "start" => { "offset" => 0 }, "end" => { "offset" => 1 } }
        }
      )
      output = Precono.to_junit([with_range, with_offset])
      expect(output).to include(">a.adoc:2:5</failure>")
      expect(output).to include(">b.adoc</failure>")
      expect(output).to include(%(<testsuite name="precono" tests="2" failures="2" skipped="0">))
    end

    it "emits an empty testsuite element" do
      expect(Precono.to_junit([])).to eq(
        "<testsuite name=\"precono\" tests=\"0\" failures=\"0\" skipped=\"0\">\n</testsuite>\n"
      )
    end
  end

  describe "to_checkstyle" do
    it "escapes XML and omits line and column when only offsets are present" do
      diag = diagnostic(
        "severity" => "warning",
        "message" => "a & b 'c'",
        "location" => {
          "artifact" => "a&b.adoc",
          "range" => { "start" => { "offset" => 0 }, "end" => { "offset" => 1 } }
        }
      )
      expect(Precono.to_checkstyle([diag])).to eq(<<~XML)
        <?xml version="1.0" encoding="utf-8"?>
        <checkstyle version="4.3">
          <file name="a&amp;b.adoc">
            <error severity="warning" message="a &amp; b &apos;c&apos;" source="precono.ACME_PARSE_ERROR" />
          </file>
        </checkstyle>
      XML
    end

    it "emits an empty checkstyle document" do
      expect(Precono.to_checkstyle([])).to eq(
        "<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<checkstyle version=\"4.3\">\n</checkstyle>\n"
      )
    end
  end

  describe "to_codeclimate" do
    it "maps severities and categories and uses the content key fingerprint" do
      diags = [
        diagnostic("severity" => "error", "code" => "ACME_E"),
        diagnostic("severity" => "warning", "code" => "ACME_W"),
        diagnostic(
          "severity" => "info",
          "code" => "ACME_I",
          "location" => {
            "artifact" => "a.adoc",
            "range" => { "start" => { "line" => 5 }, "end" => { "line" => 5 } }
          }
        )
      ]
      output = Precono.to_codeclimate(diags)
      expect(output).to end_with("\n")
      issues = JSON.parse(output)
      expect(issues.map { |issue| [issue["severity"], issue["categories"]] }).to eq(
        [["major", ["Bug"]], ["minor", ["Style"]], ["info", ["Style"]]]
      )
      expect(issues[2]["location"]).to eq(
        "path" => "a.adoc", "lines" => { "begin" => 5, "end" => 5 }
      )
      expect(issues.map { |issue| issue["fingerprint"] })
        .to eq(diags.map { |diag| Precono.content_key(diag) })
      expect(output).to eq("#{Precono.canonical_json(issues)}\n")
    end

    it "uses default lines and an empty path without a location" do
      issue = JSON.parse(Precono.to_codeclimate([diagnostic])).first
      expect(issue["location"]).to eq("path" => "", "lines" => { "begin" => 1, "end" => 1 })
      expect(Precono.to_codeclimate([])).to eq("[]\n")
    end
  end
end
