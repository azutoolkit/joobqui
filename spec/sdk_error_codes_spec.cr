require "spec"
require "json"

# The SDK layer of errors/codes.json (JQ-900..999): codes the nine SDKs (templates/sdks/<lang>) put in the failures they
# report and the lines they log. Each is spelled as a literal in every SDK, so this spec keeps registry and templates in step.
module SdkErrorCodesSpec
  ROOT      = File.expand_path("..", __DIR__)
  REGISTRY  = File.join(ROOT, "errors", "codes.json")
  TEMPLATES = File.join(ROOT, "templates", "sdks")
  LANGUAGES = %w(python typescript ruby go rust java php dotnet elixir)
  SDK_RANGE = 900..999
  CODE      = /JQ-9\d\d/
  URL       = %r{https://azutoolkit\.org/docs/joobqui/reference/error-codes#(JQ-\d+)}

  def self.entries : Array(JSON::Any)
    JSON.parse(File.read(REGISTRY))["codes"].as_a.select { |entry| entry["layer"]?.try(&.as_s?) == "sdk" }
  end

  def self.codes : Array(String)
    entries.map(&.["code"].as_s)
  end

  def self.number(code : String) : Int32
    code[3..].to_i
  end

  # Every file below *dir* (recursively), as {relative path, text}.
  def self.sources(dir : String) : Array({String, String})
    Dir.glob(File.join(dir, "**", "*"), match: :dot_files).select { |path| File.file?(path) }.sort!.map do |path|
      {path.sub(ROOT + "/", ""), File.read(path)}
    end
  end

  def self.all_sources : Array({String, String})
    sources(TEMPLATES)
  end
end

describe "the SDK layer of errors/codes.json" do
  it "has sdk entries, each a JQ-9nn code inside the declared sdk range with a unique, non-empty sdk_code" do
    entries = SdkErrorCodesSpec.entries
    entries.should_not be_empty, "errors/codes.json has no entry with layer \"sdk\""
    entries.each do |entry|
      code = entry["code"].as_s
      code.should match(/\AJQ-9\d\d\z/), "#{code} is not JQ-9nn"
      SdkErrorCodesSpec::SDK_RANGE.should contain(SdkErrorCodesSpec.number(code)), "#{code} is outside JQ-900..999"
      entry["sdk_code"]?.try(&.as_s?).to_s.strip.should_not be_empty, "#{code} has no sdk_code"
    end
    names = entries.map(&.["sdk_code"].as_s)
    names.uniq.size.should eq names.size
  end

  it "gives JQ-901 handler_not_registered and JQ-902 blueprint_refused" do
    by_code = SdkErrorCodesSpec.entries.to_h { |entry| {entry["code"].as_s, entry["sdk_code"]?.try(&.as_s?)} }
    by_code["JQ-901"]?.should eq "handler_not_registered"
    by_code["JQ-902"]?.should eq "blueprint_refused"
  end
end

describe "SDK templates and the registry" do
  SdkErrorCodesSpec::LANGUAGES.each do |language|
    it "the #{language} SDK refers to every sdk-layer code by literal" do
      codes = SdkErrorCodesSpec.codes
      codes.should_not be_empty, "the registry has no sdk codes for the #{language} SDK to refer to"
      dir = File.join(SdkErrorCodesSpec::TEMPLATES, language)
      Dir.exists?(dir).should be_true, "templates/sdks/#{language} does not exist"
      # Test files do not count: a code spelled only in a test must not satisfy the guard.
      text = SdkErrorCodesSpec.sources(dir).reject { |path, _| path.includes?("/test/") || path.includes?("_test.") }.map(&.[1]).join('\n')
      codes.each do |code|
        text.includes?(code).should be_true, "the #{language} SDK (templates/sdks/#{language}) does not mention #{code}"
      end
    end
  end

  it "mentions in the templates only codes of the registry's sdk layer" do
    known = SdkErrorCodesSpec.codes
    known.should_not be_empty, "the registry has no sdk codes, so no JQ-9nn literal under templates/sdks is allowed"
    SdkErrorCodesSpec.all_sources.each do |path, text|
      text.scan(SdkErrorCodesSpec::CODE) do |match|
        known.should contain(match[0]), "#{path} mentions #{match[0]}, which is not an sdk-layer code of errors/codes.json"
      end
    end
  end

  it "spells a docs URL only as https://azutoolkit.org/docs/joobqui/reference/error-codes#<an sdk code>" do
    known = SdkErrorCodesSpec.codes
    known.should_not be_empty, "the registry has no sdk codes, so no docs URL under templates/sdks is allowed"
    urls = 0
    SdkErrorCodesSpec.all_sources.each do |path, text|
      text.scan(SdkErrorCodesSpec::URL) do |match|
        urls += 1
        known.should contain(match[1]), "#{path} spells #{match[0]}, which is not the docs URL of an sdk code"
      end
    end
    urls.should be > 0, "no template spells a https://azutoolkit.org/docs/joobqui/reference/error-codes#JQ-9nn URL"
  end
end
