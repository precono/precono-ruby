# frozen_string_literal: true

require "json"
require "open3"
require "rbconfig"
require "tmpdir"

RSpec.describe "Release SBOM generation" do
  it "generates a deterministic CycloneDX SBOM for the current version" do
    root = File.expand_path("..", __dir__)
    Dir.mktmpdir do |dir|
      one = File.join(dir, "one.json")
      two = File.join(dir, "two.json")
      script = File.join(root, "scripts", "generate-sbom.rb")
      version_file = File.join(root, "lib", "precono", "version.rb")
      [one, two].each do |output|
        stdout, stderr, status = Open3.capture3(RbConfig.ruby, script, version_file, output)
        expect(status.success?).to be(true), stderr
        expect(stdout).to include("wrote #{output}")
      end
      expect(File.binread(one)).to eq(File.binread(two))
      document = JSON.parse(File.read(one))
      expect(document["bomFormat"]).to eq("CycloneDX")
      expect(document["specVersion"]).to eq("1.5")
      component = document.dig("metadata", "component")
      expect(component["name"]).to eq("precono")
      expect(component["version"]).to eq(Precono::VERSION)
      expect(component["purl"]).to eq("pkg:gem/precono@#{Precono::VERSION}")
      expect(document["components"]).to eq([])
    end
  end
end
