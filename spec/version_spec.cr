require "spec"
require "../src/version"

private SHARD_YML = File.expand_path("../shard.yml", __DIR__)
private SRC_DIR   = File.expand_path("../src", __DIR__)

describe "JoobQUI::VERSION" do
  it "is the version in shard.yml" do
    declared = File.read_lines(SHARD_YML).find!(&.starts_with?("version:")).split(':', 2).last.strip
    JoobQUI::VERSION.should eq declared
  end

  it "is a plain X.Y.Z number" do
    JoobQUI::VERSION.should match(/\A\d+\.\d+\.\d+\z/)
  end

  it "has no second copy of the number in src/" do
    own = File.join(SRC_DIR, "version.cr")
    copies = Dir.glob(File.join(SRC_DIR, "**", "*.cr")).reject { |path| path == own }
      .select { |path| File.read(path).includes?(%("#{JoobQUI::VERSION}")) }
    copies.should be_empty
  end
end
