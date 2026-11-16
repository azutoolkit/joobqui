require "../../src/joobqui"
require "../api/support"

private def snapshot(dir : String) : Hash(String, String)
  Dir.glob(File.join(dir, "**", "*"), match: :dot_files)
    .reject { |path| File.directory?(path) }
    .to_h { |path| {path.lchop(dir + "/"), File.read(path)} }
end

describe JoobQUI::SdkGenerator do
  it "generates the Elixir SDK, and a second run writes the same bytes" do
    JoobQUI::SdkGenerator::LANGUAGES.should contain("elixir")
    target = File.join(Dir.tempdir, "joobqui-sdk-#{Random::Secure.hex(6)}")
    begin
      JoobQUI::SdkGenerator.generate_all(output_dir: target, only_lang: "elixir")
      first = snapshot(File.join(target, "elixir"))
      %w[mix.exs README.md LICENSE lib/joobq.ex].each { |file| first.keys.should contain(file) }
      first.each_value(&.includes?("{%").should(be_false))

      JoobQUI::SdkGenerator.generate_all(output_dir: target, only_lang: "elixir")
      snapshot(File.join(target, "elixir")).should eq(first)
    ensure
      FileUtils.rm_rf(target)
    end
  end
end
