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
      committed = snapshot("sdks/elixir")
      first.keys.sort.should eq(committed.keys.sort)
      first.each { |file, bytes| {file, bytes}.should eq({file, committed[file]}) }

      JoobQUI::SdkGenerator.generate_all(output_dir: target, only_lang: "elixir")
      snapshot(File.join(target, "elixir")).should eq(first)
    ensure
      FileUtils.rm_rf(target)
    end
  end

  it "refuses a language that is not one of its own before it writes anything" do
    # templates/sdks/../sdks/elixir is the elixir templates, so only the list of languages stops this one.
    root = File.join(Dir.tempdir, "joobqui-sdk-#{Random::Secure.hex(6)}")
    target = File.join(root, "out")
    begin
      expect_raises(ArgumentError, /Unknown SDK language "..\/sdks\/elixir"/) do
        JoobQUI::SdkGenerator.generate_all(output_dir: target, only_lang: "../sdks/elixir")
      end
      Dir.exists?(root).should be_false
    ensure
      FileUtils.rm_rf(root)
    end
  end
end
