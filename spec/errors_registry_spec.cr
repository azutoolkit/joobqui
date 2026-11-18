require "spec"
require "json"
require "joobq"

# errors/codes.json is the one registry of JQ-xxx error codes (JoobQ, JoobQ Pro, the API, the console, the SDKs).
module ErrorsRegistrySpec
  PATH = File.expand_path("../errors/codes.json", __DIR__)

  RANGES = {
    "joobq"   => 100..599,
    "pro"     => 600..799,
    "api"     => 800..899,
    "console" => 800..899,
    "sdk"     => 900..999,
  }

  def self.document : JSON::Any
    JSON.parse(File.read(PATH))
  end

  def self.codes : Array(JSON::Any)
    document["codes"].as_a
  end

  def self.number(code : String) : Int32
    code[3..].to_i
  end
end

describe "errors/codes.json" do
  it "exists, parses, is format 1 and declares the four ranges" do
    File.exists?(ErrorsRegistrySpec::PATH).should be_true
    doc = ErrorsRegistrySpec.document
    doc["format"].as_i.should eq 1
    doc["ranges"].as_h.keys.sort!.should eq ["api", "joobq", "pro", "sdk"]
    doc["ranges"]["joobq"].as_a.map(&.as_s).should eq ["JQ-100", "JQ-599"]
    doc["ranges"]["pro"].as_a.map(&.as_s).should eq ["JQ-600", "JQ-799"]
    doc["ranges"]["api"].as_a.map(&.as_s).should eq ["JQ-800", "JQ-899"]
    doc["ranges"]["sdk"].as_a.map(&.as_s).should eq ["JQ-900", "JQ-999"]
  end

  it "gives every entry a code, title, summary, fix, url, layer and since" do
    ErrorsRegistrySpec.codes.should_not be_empty
    ErrorsRegistrySpec.codes.each do |entry|
      %w(code title summary fix url layer since).each do |field|
        entry[field]?.try(&.as_s?).to_s.strip.should_not be_empty, "#{entry["code"]?} has no #{field}"
      end
      ErrorsRegistrySpec::RANGES.keys.should contain(entry["layer"].as_s)
    end
  end

  it "writes codes as JQ-nnn and the url as https://joobq.io/errors/<code>" do
    ErrorsRegistrySpec.codes.should_not be_empty
    ErrorsRegistrySpec.codes.each do |entry|
      code = entry["code"].as_s
      (code =~ /\AJQ-\d{3}\z/).should_not be_nil, "#{code} is not JQ-nnn"
      entry["url"].as_s.should eq "https://joobq.io/errors/#{code}"
    end
  end

  it "has unique codes, sorted" do
    codes = ErrorsRegistrySpec.codes.map(&.["code"].as_s)
    codes.should_not be_empty
    codes.uniq.size.should eq codes.size
    codes.should eq codes.sort
  end

  it "keeps every code inside the range of its layer" do
    ErrorsRegistrySpec.codes.should_not be_empty
    ErrorsRegistrySpec.codes.each do |entry|
      code = entry["code"].as_s
      layer = entry["layer"].as_s
      ErrorsRegistrySpec::RANGES[layer].should contain(ErrorsRegistrySpec.number(code)), "#{code} is outside the #{layer} range"
    end
  end

  describe "the joobq layer" do
    regenerate = "regenerate the registry with script/errors-export (a JoobQ bump that adds or changes a code must be exported)"

    it "is identical to the codes JoobQ ships" do
      registry = ErrorsRegistrySpec.codes.select { |entry| entry["layer"].as_s == "joobq" }
      registry.should_not be_empty, regenerate
      by_code = registry.to_h { |entry| {entry["code"].as_s, entry} }
      JoobQ::ErrorCodes.all.each do |shipped|
        entry = by_code[shipped.code]?
        entry.should_not be_nil, "#{shipped.code} is shipped by JoobQ but missing from errors/codes.json: #{regenerate}"
        next unless entry
        {% for field in %w(code title summary fix url) %}
          entry[{{ field }}].as_s.should eq(shipped.{{ field.id }}), "#{shipped.code} #{ {{ field }} } differs from JoobQ's: #{regenerate}"
        {% end %}
      end
    end

    it "holds no code JoobQ does not ship" do
      shipped = JoobQ::ErrorCodes.all.map(&.code)
      registry = ErrorsRegistrySpec.codes.select { |entry| entry["layer"].as_s == "joobq" }.map(&.["code"].as_s)
      registry.should_not be_empty, regenerate
      (registry - shipped).should be_empty
    end
  end
end
