# frozen_string_literal: true

require "json"
require "open3"
require "rbconfig"

RSpec.describe "Embedded schema loading" do
  it "does not read files while loading schema documents" do
    expect(File).not_to receive(:read)
    expect(Precono::Schema::DIAGNOSTIC["$id"]).to end_with("/schema/0.3/diagnostic.schema.json")
    expect(Precono::Schema.enum_values("severity")).to include("error")
    expect(Precono::Schema.schema_target_source("manifest")).to include("0.3.0")
  end

  it "requires precono cleanly even when File.read is stubbed" do
    script = <<~RUBY
      require "json"
      module StubFileRead
        def read(*)
          "<CodeList></CodeList>"
        end
      end
      File.singleton_class.prepend(StubFileRead)
      require "precono"
      raise "schema not loaded" unless Precono::Schema::DIAGNOSTIC["$id"].end_with?("/diagnostic.schema.json")
      raise "validation failed" unless Precono.validate("diagnostic", {
        "code" => "ACME_PARSE_ERROR", "severity" => "error", "message" => "x", "source" => "acme"
      }).empty?
      raise "enum missing" unless Precono::Schema.enum_values("severity").include?("error")
      source = Precono::Schema.schema_target_source("manifest")
      raise "manifest missing" unless JSON.parse(source)["schema_version"] == "0.3.0"
      puts "ok"
    RUBY
    stdout, stderr, status = Open3.capture3(
      RbConfig.ruby, "-I", File.expand_path("../lib", __dir__), "-e", script
    )
    expect(status.success?).to be(true), "stderr: #{stderr}"
    expect(stdout.strip).to eq("ok")
  end

  it "prints embedded schema documents without reading files" do
    expect(File).not_to receive(:read)
    out = StringIO.new
    err = StringIO.new
    code = Precono::CLI.new(out: out, err: err).run(["schema", "diagnostic"])
    expect(code).to eq(0)
    expect(JSON.parse(out.string)["$id"]).to end_with("/schema/0.3/diagnostic.schema.json")
  end

  it "matches the schema submodule documents" do
    root = File.expand_path("..", __dir__)
    Dir.glob(File.join(root, "precono-schema", "schema", "*.json")).each do |path|
      name = File.basename(path)
      expect(Precono::SchemaData::SOURCES[name]).to eq(File.read(path, encoding: "UTF-8"))
    end
    expect(Precono::SchemaData::SOURCES["manifest.json"]).to eq(
      File.read(File.join(root, "precono-schema", "manifest.json"), encoding: "UTF-8")
    )
  end
end
