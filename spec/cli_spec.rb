# frozen_string_literal: true

require_relative "spec_helper"
require "json"
require "open3"
require "rbconfig"
require "stringio"
require "tmpdir"

RSpec.describe Precono::CLI do
  around do |example|
    Dir.mktmpdir("precono-cli") do |dir|
      @dir = dir
      example.run
    end
  end

  let(:out) { StringIO.new }
  let(:err) { StringIO.new }

  let(:diagnostic) do
    {
      "code" => "ACME_PARSE_ERROR",
      "severity" => "error",
      "message" => "Unexpected token at line 1",
      "source" => "acme"
    }
  end

  let(:diagnostics) { { "diagnostics" => [diagnostic] } }

  let(:log_event) do
    {
      "timestamp" => "2026-12-29T02:00:00Z",
      "channel" => "acme.parse",
      "level" => "info",
      "message" => "Parsing started"
    }
  end

  let(:channel) do
    { "name" => "acme.parse", "level" => "info", "source" => "acme" }
  end

  let(:profiles_doc) do
    JSON.parse(File.read(File.expand_path("../testsuite/vectors/profiles.json", __dir__)))
  end

  def run_cli(*argv)
    code = described_class.run(argv, out: out, err: err)
    [code, out.string, err.string]
  end

  def write_json(name, document)
    path = File.join(@dir, name)
    File.write(path, JSON.generate(document))
    path
  end

  def write_raw(name, text)
    path = File.join(@dir, name)
    File.write(path, text)
    path
  end

  describe "detect_target" do
    it "dispatches on the document fields" do
      expect(described_class.detect_target("diagnostics" => [])).to eq("diagnostics")
      expect(described_class.detect_target("channel" => "acme.parse",
                                           "timestamp" => "2026-12-29T02:00:00Z")).to eq("log_event")
      expect(described_class.detect_target("severity" => "error", "code" => "X")).to eq("diagnostic")
      expect(described_class.detect_target("name" => "acme.parse", "level" => "info",
                                           "source" => "acme")).to eq("channel")
      expect(described_class.detect_target("other" => true)).to be_nil
      expect(described_class.detect_target([])).to be_nil
    end

    it "uses the canonical precedence on partial documents" do
      expect(described_class.detect_target("severity" => "error")).to eq("diagnostic")
      expect(described_class.detect_target("code" => "ACME_X")).to eq("diagnostic")
      expect(described_class.detect_target("channel" => "acme.parse")).to eq("log_event")
      expect(described_class.detect_target("timestamp" => "2026-12-29T02:00:00Z")).to eq("log_event")
      expect(described_class.detect_target("name" => "acme.parse")).to eq("channel")
      expect(described_class.detect_target("level" => "info", "source" => "acme")).to eq("channel")
      expect(described_class.detect_target("message" => {})).to eq("stream_envelope")
      expect(described_class.detect_target("message" => { "code" => "ACME_X" },
                                           "timestamp" => "2026-12-29T02:00:00Z")).to eq("stream_envelope")
      expect(described_class.detect_target("tool" => { "name" => "acme" })).to eq("provenance")
      expect(described_class.detect_target("input_digest" => {})).to eq("provenance")
      expect(described_class.detect_target("sampling" => { "rate" => 0.5 })).to eq("policy")
    end
  end

  describe "precono schema and version" do
    it "lists the schema target names" do
      code, stdout, stderr = run_cli("schema")
      expect(code).to eq(0)
      expect(stderr).to eq("")
      names = stdout.split
      expect(names).to include("diagnostic", "stream_envelope", "policy", "enums", "dictionary_data", "manifest")
    end

    it "prints an embedded schema document" do
      code, stdout, = run_cli("schema", "diagnostic")
      expect(code).to eq(0)
      document = JSON.parse(stdout)
      expect(document["$id"]).to end_with("/schema/0.3/diagnostic.schema.json")
    end

    it "prints the manifest document" do
      code, stdout, = run_cli("schema", "manifest")
      expect(code).to eq(0)
      expect(JSON.parse(stdout)["schema_version"]).to eq("0.3.0")
    end

    it "rejects an unknown schema target with exit 2" do
      code, stdout, stderr = run_cli("schema", "nope")
      expect(code).to eq(2)
      expect(stdout).to eq("")
      expect(stderr).to include("unknown schema target")
    end

    it "prints the version via --version" do
      code, stdout, = run_cli("--version")
      expect(code).to eq(0)
      expect(stdout.strip).to eq(Precono::VERSION)
    end

    it "prints the version via the version command" do
      code, stdout, = run_cli("version")
      expect(code).to eq(0)
      expect(stdout.strip).to eq(Precono::VERSION)
    end
  end

  describe "precono validate" do
    it "accepts valid Diagnostic, Diagnostics, LogEvent and Channel documents" do
      paths = [
        write_json("diagnostic.json", diagnostic),
        write_json("diagnostics.json", diagnostics),
        write_json("event.json", log_event),
        write_json("channel.json", channel)
      ]

      code, stdout, stderr = run_cli("validate", *paths)
      expect(code).to eq(0)
      expect(stdout).to eq("")
      expect(stderr).to eq("")
    end

    it "reports one line per violation and exits non-zero" do
      path = write_json("bad.json", diagnostic.merge("severity" => "critical"))

      code, stdout, stderr = run_cli("validate", path)
      expect(code).to eq(1)
      expect(stdout.lines).to eq(["#{path}: /severity [enum]\n"])
      expect(stderr).to eq("")
    end

    it "reports multiple violations on separate lines" do
      path = write_json("bad.json", diagnostic.merge("severity" => "critical", "code" => "acme lowercase"))

      code, stdout, = run_cli("validate", path)
      expect(code).to eq(1)
      expect(stdout.lines).to contain_exactly(
        "#{path}: /severity [enum]\n",
        "#{path}: /code [pattern]\n"
      )
    end

    it "reports violations inside a Diagnostics payload with indexed pointers" do
      bad_item = diagnostic.merge("code" => "acme lowercase")
      path = write_json("bad-diagnostics.json", { "diagnostics" => [diagnostic, bad_item] })

      code, stdout, = run_cli("validate", path)
      expect(code).to eq(1)
      expect(stdout.lines).to eq(["#{path}: /diagnostics/1/code [pattern]\n"])
    end

    it "reports invalid JSON and documents of unknown type" do
      bad_json = write_raw("broken.json", "{not json")
      unknown = write_json("unknown.json", { "hello" => "world" })

      code, stdout, stderr = run_cli("validate", bad_json, unknown)
      expect(code).to eq(1)
      expect(stdout).to eq("")
      expect(stderr).to include("#{bad_json}: invalid JSON")
      expect(stderr).to include("#{unknown}: cannot determine Precono message type")
    end

    it "exits 2 for a missing file" do
      missing = File.join(@dir, "missing.json")

      code, _stdout, stderr = run_cli("validate", missing)
      expect(code).to eq(2)
      expect(stderr).to include("cannot read #{missing}")
    end

    it "exits 2 with usage when no files are given" do
      code, _stdout, stderr = run_cli("validate")
      expect(code).to eq(2)
      expect(stderr).to include("Usage: precono validate")
    end

    it "documents --profile and --registry in validate --help" do
      code, stdout, = run_cli("validate", "--help")
      expect(code).to eq(0)
      expect(stdout).to include("--profile FILE", "--registry FILE", "Usage: precono validate")
    end

    describe "--profile and --registry" do
      let(:acme_profile_path) { write_json("acme.json", profiles_doc["profiles"]["acme"]) }

      let(:registry_path) do
        write_json("profiles.json", { "profiles" => profiles_doc["profiles"] })
      end

      it "accepts a diagnostic matching the profile (source, code, extension)" do
        message = diagnostic.merge("metadata" => { "acme.record_id" => "REC-12345" })
        path = write_json("message.json", message)

        code, stdout, stderr = run_cli("validate", "--profile", acme_profile_path, path)
        expect(code).to eq(0)
        expect(stdout).to eq("")
        expect(stderr).to eq("")
      end

      it "validates against the registry from --registry files" do
        message = diagnostic.merge("code" => "GLOBEX_COMPILE_ERROR", "source" => "globex",
                                   "metadata" => { "globex.document_type" => "article" })
        path = write_json("message.json", message)

        code, stdout, stderr = run_cli("validate", "--registry", registry_path, path)
        expect(code).to eq(0)
        expect(stdout).to eq("")
        expect(stderr).to eq("")
      end

      it "combines profiles from --profile and --registry" do
        message = diagnostic.merge("code" => "GLOBEX_COMPILE_ERROR", "source" => "globex")
        path = write_json("message.json", message)

        code, stdout, = run_cli("validate", "--profile", acme_profile_path,
                                "--registry", registry_path, path)
        expect(code).to eq(0)
        expect(stdout).to eq("")
      end

      it "rejects an unregistered source, wrong code namespace and undeclared extension" do
        bad_source = write_json("source.json", diagnostic.merge("source" => "unregistered",
                                                                "code" => "UNREGISTERED_CODE"))
        bad_code = write_json("code.json", diagnostic.merge("code" => "GLOBEX_COMPILE_ERROR"))
        bad_ext = write_json("ext.json", diagnostic.merge("metadata" => { "acme.unknown_extension" => "x" }))

        code, stdout, = run_cli("validate", "--profile", acme_profile_path,
                                bad_source, bad_code, bad_ext)
        expect(code).to eq(1)
        expect(stdout.lines).to eq([
          "#{bad_source}: /source [unregistered_source]\n",
          "#{bad_code}: /code [namespace]\n",
          "#{bad_ext}: /metadata/acme.unknown_extension [undeclared_extension]\n"
        ])
      end

      it "rejects an extension of the wrong declared type" do
        bad_type = write_json("type.json", diagnostic.merge("metadata" => { "acme.record_id" => 42 }))

        code, stdout, = run_cli("validate", "--profile", acme_profile_path, bad_type)
        expect(code).to eq(1)
        expect(stdout.lines).to eq(["#{bad_type}: /metadata/acme.record_id [type]\n"])
      end

      it "validates each diagnostic item of a Diagnostics payload against the registry" do
        path = write_json("collection.json",
                          { "diagnostics" => [diagnostic, diagnostic.merge("source" => "globex")] })

        code, stdout, = run_cli("validate", "--profile", acme_profile_path, path)
        expect(code).to eq(1)
        expect(stdout.lines).to eq(["#{path}: /diagnostics/1/source [unregistered_source]\n"])
      end

      it "lints profile files without message files" do
        code, stdout, stderr = run_cli("validate", "--profile", acme_profile_path)
        expect(code).to eq(0)
        expect(stdout).to eq("")
        expect(stderr).to eq("")
      end

      it "reports profile namespace lint violations" do
        bad_profile = profiles_doc["profiles"]["acme"].merge(
          "codes" => { "WRONG_PREFIX_CODE" => { "source" => "acme", "summary" => "Wrong." } }
        )
        path = write_json("bad-profile.json", bad_profile)

        code, stdout, = run_cli("validate", "--profile", path)
        expect(code).to eq(1)
        expect(stdout.lines).to eq(["#{path}: /codes/WRONG_PREFIX_CODE [namespace]\n"])
      end

      it "reports profile JSON parse errors and exits non-zero" do
        bad = write_raw("bad-profile.json", "{")

        code, _stdout, stderr = run_cli("validate", "--profile", bad, write_json("m.json", diagnostic))
        expect(code).to eq(1)
        expect(stderr).to include("#{bad}: invalid JSON")
      end
    end
  end

  describe "precono canonicalize" do
    it "prints RFC 8785 canonical JSON" do
      path = write_raw("doc.json", '{ "b": 1, "a": "x", "n": 1.0 }')

      code, stdout, stderr = run_cli("canonicalize", path)
      expect(code).to eq(0)
      expect(stdout).to eq("{\"a\":\"x\",\"b\":1,\"n\":1}\n")
      expect(stderr).to eq("")
    end

    it "canonicalizes a Precono document" do
      path = write_json("diag.json", diagnostic)

      code, stdout, = run_cli("canonicalize", path)
      expect(code).to eq(0)
      expect(stdout).to eq("#{Precono.canonical_json(diagnostic)}\n")
    end

    it "exits 1 on invalid JSON" do
      path = write_raw("bad.json", "{")

      code, _stdout, stderr = run_cli("canonicalize", path)
      expect(code).to eq(1)
      expect(stderr).to include("#{path}: invalid JSON")
    end

    it "exits 2 with usage when given the wrong number of files" do
      code, _stdout, stderr = run_cli("canonicalize")
      expect(code).to eq(2)
      expect(stderr).to include("Usage: precono canonicalize FILE")
    end
  end

  describe "command dispatch" do
    it "prints usage for --help" do
      code, stdout, = run_cli("--help")
      expect(code).to eq(0)
      expect(stdout).to include("validate", "canonicalize", "Usage: precono COMMAND")
    end

    it "prints the version for --version" do
      code, stdout, = run_cli("--version")
      expect(code).to eq(0)
      expect(stdout.strip).to eq(Precono::VERSION)
    end

    it "prints usage when run without a command" do
      code, stdout, = run_cli
      expect(code).to eq(0)
      expect(stdout).to include("Usage: precono COMMAND")
    end

    it "exits 2 for an unknown command" do
      code, _stdout, stderr = run_cli("frobnicate")
      expect(code).to eq(2)
      expect(stderr).to include("unknown command: frobnicate")
    end
  end

  describe "precono validate stream envelopes" do
    it "detects and validates a stream envelope" do
      envelope = {
        "schema_version" => "0.3.0",
        "seq" => 0,
        "message" => diagnostic
      }
      expect(described_class.detect_target(envelope)).to eq("stream_envelope")
      path = write_json("envelope.json", envelope)

      code, stdout, stderr = run_cli("validate", path)
      expect(code).to eq(0)
      expect(stdout).to eq("")
      expect(stderr).to eq("")
    end

    it "reports message violations under /message" do
      envelope = {
        "message" => diagnostic.merge("severity" => "critical")
      }
      path = write_json("bad-envelope.json", envelope)

      code, stdout, = run_cli("validate", path)
      expect(code).to eq(1)
      expect(stdout.lines).to include("#{path}: /message/severity [enum]\n")
    end
  end

  describe "precono validate --strict" do
    it "validates diagnostic codes against the profile code dictionary" do
      lifecycle_path = write_json("lifecycle.json", profiles_doc["profiles"]["lifecycle"])
      declared = write_json("declared.json", diagnostic.merge("code" => "LIFECYCLE_NEW",
                                                              "source" => "lifecycle"))
      deprecated = write_json("deprecated.json", diagnostic.merge("code" => "LIFECYCLE_OLD",
                                                                  "source" => "lifecycle"))
      unknown = write_json("unknown.json", diagnostic.merge("code" => "LIFECYCLE_OTHER",
                                                            "source" => "lifecycle"))

      code, stdout, = run_cli("validate", "--profile", lifecycle_path, "--strict",
                              declared, deprecated, unknown)
      expect(code).to eq(1)
      expect(stdout.lines).to contain_exactly(
        "#{deprecated}: /code [deprecated_code]\n",
        "#{unknown}: /code [unknown_code]\n"
      )
    end

    it "documents --strict in validate --help" do
      code, stdout, = run_cli("validate", "--help")
      expect(code).to eq(0)
      expect(stdout).to include("--strict")
    end
  end

  describe "precono collect" do
    let(:second_diagnostic) do
      diagnostic.merge("code" => "ACME_ITEM_NOT_FOUND", "severity" => "warning",
                       "message" => "Item not found.")
    end

    it "merges diagnostics from JSON, JSONL and stream envelopes in input order" do
      bare = write_json("bare.json", diagnostic)
      payload = write_json("payload.json", { "diagnostics" => [second_diagnostic] })
      jsonl = write_raw("lines.jsonl",
                        "#{JSON.generate(diagnostic)}\n" \
                        "#{JSON.generate(log_event)}\n" \
                        "\n" \
                        "#{JSON.generate(second_diagnostic)}\n")
      envelope = write_json("envelope.json",
                            { "seq" => 4, "message" => diagnostic.merge("message" => "From envelope") })

      code, stdout, stderr = run_cli("collect", "--merge", bare, payload, jsonl, envelope)
      expect(code).to eq(0)
      expect(stderr).to eq("")

      result = JSON.parse(stdout)
      expect(result["schema_version"]).to eq("0.3.0")
      expect(result["diagnostics"].map { |item| item["message"] }).to eq(
        ["Unexpected token at line 1", "Item not found.",
         "Unexpected token at line 1", "Item not found.", "From envelope"]
      )
      expect(result["diagnostics"]).to all(include("schema_version" => "0.3.0"))
    end

    it "writes the payload to --output FILE" do
      bare = write_json("bare.json", diagnostic)
      output = File.join(@dir, "out.json")

      code, stdout, stderr = run_cli("collect", "--merge", "--output", output, bare)
      expect(code).to eq(0)
      expect(stdout).to eq("")
      expect(stderr).to eq("")
      expect(JSON.parse(File.read(output))["diagnostics"].length).to eq(1)
    end

    it "reports validation errors and exits 1 without writing the payload" do
      bad = write_json("bad.json", diagnostic.merge("severity" => "critical"))
      output = File.join(@dir, "out.json")

      code, stdout, = run_cli("collect", "--merge", "--output", output, bad)
      expect(code).to eq(1)
      expect(stdout).to include("#{bad}: /severity [enum]")
      expect(File.exist?(output)).to be(false)
    end

    it "exits 1 on an invalid JSONL line" do
      path = write_raw("broken.jsonl", "#{JSON.generate(diagnostic)}\n{not json}\n")

      code, _stdout, stderr = run_cli("collect", "--merge", path)
      expect(code).to eq(1)
      expect(stderr).to include("#{path}: invalid JSON")
    end

    it "exits 2 for a missing file" do
      missing = File.join(@dir, "missing.json")

      code, _stdout, stderr = run_cli("collect", "--merge", missing)
      expect(code).to eq(2)
      expect(stderr).to include("cannot read #{missing}")
    end

    it "applies --profile and --strict to collected diagnostics" do
      lifecycle_path = write_json("lifecycle.json", profiles_doc["profiles"]["lifecycle"])
      first = write_json("first.json", diagnostic.merge("code" => "LIFECYCLE_NEW",
                                                        "source" => "lifecycle"))
      second = write_json("second.json", diagnostic.merge("code" => "LIFECYCLE_OLD",
                                                          "source" => "lifecycle"))

      code, stdout, = run_cli("collect", "--merge", "--profile", lifecycle_path, "--strict",
                              first, second)
      expect(code).to eq(1)
      expect(stdout).to include("#{second}: /code [deprecated_code]")
    end

    it "documents the command and --merge in help" do
      code, stdout, = run_cli("--help")
      expect(code).to eq(0)
      expect(stdout).to include("collect")

      code, stdout, = run_cli("collect", "--help")
      expect(code).to eq(0)
      expect(stdout).to include("--merge", "Usage: precono collect")
    end
  end

  describe "precono fix" do
    def fix_edit(artifact, start_offset, end_offset, replacement)
      {
        "location" => {
          "artifact" => artifact,
          "range" => {
            "start" => { "offset" => start_offset },
            "end" => { "offset" => end_offset }
          }
        },
        "replacement" => replacement
      }
    end

    def fix_diagnostic(artifact, start_offset, end_offset, replacement,
                       applicability: "safe", code: "ACME_FIX")
      diagnostic.merge(
        "code" => code,
        "fix" => {
          "applicability" => applicability,
          "edits" => [fix_edit(artifact, start_offset, end_offset, replacement)]
        }
      )
    end

    it "applies safe fixes and prints canonical JSON" do
      artifact_path = write_raw("a.txt", "hello world")
      diagnostics_path = write_json("diagnostics.json",
                                    [fix_diagnostic(artifact_path, 0, 5, "goodbye")])

      code, stdout, stderr = run_cli("fix", diagnostics_path, artifact_path)
      expect(code).to eq(0)
      expect(stderr).to eq("")
      expect(stdout).to eq(
        Precono.canonical_json(
          { "sources" => { artifact_path => "goodbye world" },
            "applied" => 1, "skipped" => 0 }
        ) + "\n"
      )
      expect(File.read(artifact_path)).to eq("hello world")
    end

    it "accepts a Diagnostics payload and applies unsafe fixes only with --unsafe --in-place" do
      artifact_path = write_raw("a.txt", "hello world")
      payload = { "diagnostics" => [fix_diagnostic(artifact_path, 0, 5, "X", applicability: "unsafe")] }
      diagnostics_path = write_json("diagnostics.json", payload)

      code, stdout, = run_cli("fix", diagnostics_path, artifact_path)
      expect(code).to eq(0)
      result = JSON.parse(stdout)
      expect(result["applied"]).to eq(0)
      expect(result["skipped"]).to eq(1)
      expect(File.read(artifact_path)).to eq("hello world")

      out.truncate(0)
      out.rewind
      err.truncate(0)
      err.rewind
      code, stdout, stderr = run_cli("fix", "--unsafe", "--in-place", diagnostics_path, artifact_path)
      expect(code).to eq(0)
      expect(stderr).to eq("")
      expect(JSON.parse(stdout)["applied"]).to eq(1)
      expect(File.binread(artifact_path).force_encoding(Encoding::UTF_8)).to eq("X world")
    end

    it "keys sources by the artifact path as given on the command line" do
      write_raw("a.txt", "hello world")
      diagnostics_path = write_json("diagnostics.json",
                                    [fix_diagnostic("a.txt", 0, 5, "X")])

      code, stdout, = Dir.chdir(@dir) { run_cli("fix", File.basename(diagnostics_path), "a.txt") }
      expect(code).to eq(0)
      expect(JSON.parse(stdout)["sources"]).to have_key("a.txt")
      expect(Dir.chdir(@dir) { File.read("a.txt") }).to eq("hello world")
    end

    it "rewrites changed files in place with --in-place" do
      changed = write_raw("changed.txt", "hello world")
      unchanged = write_raw("unchanged.txt", "untouched")
      diagnostics_path = write_json("diagnostics.json",
                                    [fix_diagnostic(changed, 0, 5, "X")])

      code, stdout, = run_cli("fix", "--in-place", diagnostics_path, changed, unchanged)
      expect(code).to eq(0)
      expect(JSON.parse(stdout)["sources"]).to eq(
        changed => "X world", unchanged => "untouched"
      )
      expect(File.binread(changed).force_encoding(Encoding::UTF_8)).to eq("X world")
      expect(File.binread(unchanged).force_encoding(Encoding::UTF_8)).to eq("untouched")
    end

    it "exits 1 for invalid JSON and wrong-shaped diagnostics documents" do
      artifact_path = write_raw("a.txt", "hello world")
      bad_json = write_raw("bad.json", "{not json")
      wrong_shape = write_json("wrong.json", { "hello" => "world" })

      code, stdout, stderr = run_cli("fix", bad_json, artifact_path)
      expect(code).to eq(1)
      expect(stdout).to eq("")
      expect(stderr).to include("invalid JSON")

      code, stdout, stderr = run_cli("fix", wrong_shape, artifact_path)
      expect(code).to eq(1)
      expect(stdout).to eq("")
      expect(stderr).to include("expected a Diagnostics payload or a JSON array of diagnostics")
    end

    it "exits 2 for usage and IO errors" do
      artifact_path = write_raw("a.txt", "hello world")
      diagnostics_path = write_json("diagnostics.json", [])

      code, _stdout, stderr = run_cli("fix", diagnostics_path)
      expect(code).to eq(2)
      expect(stderr).to include("Usage: precono fix")

      code, _stdout, stderr = run_cli("fix", File.join(@dir, "missing.json"), artifact_path)
      expect(code).to eq(2)
      expect(stderr).to include("cannot read")

      code, _stdout, stderr = run_cli("fix", diagnostics_path, File.join(@dir, "missing.txt"))
      expect(code).to eq(2)
      expect(stderr).to include("cannot read")
    end

    it "documents the command in help" do
      code, stdout, = run_cli("--help")
      expect(code).to eq(0)
      expect(stdout).to include("fix", "migrate")

      code, stdout, = run_cli("fix", "--help")
      expect(code).to eq(0)
      expect(stdout).to include("Usage: precono fix", "--unsafe", "--in-place")
    end
  end

  describe "precono migrate" do
    it "prints the canonical JSON of the migrated document" do
      input = {
        "schema_version" => "0.1.0",
        "code" => "ACME_PARSE_ERROR",
        "severity" => "error",
        "message" => "Bad token",
        "source" => "acme",
        "location" => { "document" => "sources/a.adoc", "line" => 4, "column" => 2 }
      }
      expected = {
        "schema_version" => "0.3.0",
        "code" => "ACME_PARSE_ERROR",
        "severity" => "error",
        "message" => "Bad token",
        "source" => "acme",
        "location" => {
          "artifact" => "sources/a.adoc",
          "range" => {
            "start" => { "line" => 4, "column" => 2 },
            "end" => { "line" => 4, "column" => 2 }
          }
        }
      }
      path = write_json("old.json", input)

      code, stdout, stderr = run_cli("migrate", path)
      expect(code).to eq(0)
      expect(stderr).to eq("")
      expect(stdout).to eq("#{Precono.canonical_json(expected)}\n")
    end

    it "exits 1 on invalid JSON" do
      path = write_raw("bad.json", "{not json")
      code, stdout, stderr = run_cli("migrate", path)
      expect(code).to eq(1)
      expect(stdout).to eq("")
      expect(stderr).to include("invalid JSON")
    end

    it "exits 2 for usage and IO errors" do
      code, _stdout, stderr = run_cli("migrate")
      expect(code).to eq(2)
      expect(stderr).to include("Usage: precono migrate")

      code, _stdout, stderr = run_cli("migrate", File.join(@dir, "missing.json"))
      expect(code).to eq(2)
      expect(stderr).to include("cannot read")
    end

    it "documents the command in help" do
      code, stdout, = run_cli("migrate", "--help")
      expect(code).to eq(0)
      expect(stdout).to include("Usage: precono migrate")
    end
  end

  it "runs the bin/precono executable" do
    path = write_json("doc.json", { "b" => 1, "a" => 2 })
    bin = File.expand_path("../bin/precono", __dir__)

    stdout, stderr, status = Open3.capture3(RbConfig.ruby, bin, "canonicalize", path)
    expect(status.exitstatus).to eq(0)
    expect(stderr).to eq("")
    expect(stdout).to eq("{\"a\":2,\"b\":1}\n")
  end
end
