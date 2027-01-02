# frozen_string_literal: true

RSpec.describe "Runtime version alignment" do
  it "shares the engine major.minor with the schema version" do
    expect(Precono::VERSION.split(".").first(2)).to eq(Precono::SCHEMA_VERSION.split(".").first(2))
  end
end
