require "spec"
require "json"
require "joobq"
require "joobq/src/pro/error_codes"

# errors/codes.json is the one registry of JQ-xxx error codes (JoobQ, JoobQ Pro, the API, the console, the SDKs), and
# errors/issued.txt the append-only list of every code it ever gave (see script/errors_export.cr for the policy).
module ErrorsRegistrySpec
  PATH   = File.expand_path("../errors/codes.json", __DIR__)
  ISSUED = File.expand_path("../errors/issued.txt", __DIR__)

  # The API and the console share the API's ranges: JQ-800..899 (closed: full) and its four-digit overflow JQ-8000..8999.
  RANGES = {
    "joobq"   => [100..599],
    "pro"     => [600..799],
    "api"     => [800..899, 8000..8999],
    "console" => [800..899, 8000..8999],
    "sdk"     => [900..999],
  }

  # The numbers of the closed range JQ-800..899 that were never given: reserved for good, never assigned.
  RESERVED = [800, 834, 835..839, 844..849, 865..869, 874..879].flat_map { |n| n.is_a?(Range) ? n.to_a : [n] }

  def self.document : JSON::Any
    JSON.parse(File.read(PATH))
  end

  def self.codes : Array(JSON::Any)
    document["codes"].as_a
  end

  def self.number(code : String) : Int32
    code[3..].to_i
  end

  # Whether *code* is well formed for *layer*: JQ- and three digits, or four for the API's and the console's overflow,
  # inside one of the layer's ranges.
  def self.valid?(layer : String, code : String) : Bool
    ranges = RANGES[layer]? || return false
    digits = layer.in?("api", "console") ? /\AJQ-(?:[1-9]\d{2}|[1-9]\d{3})\z/ : /\AJQ-[1-9]\d{2}\z/
    return false unless digits.matches?(code)
    ranges.any?(&.includes?(number(code)))
  end

  # The codes each library ships: JoobQ's, and JoobQ Pro's (JoobQPro::ErrorCodes, the same shape).
  def self.shipped(layer : String) : Array(JoobQ::ErrorCode)
    case layer
    when "joobq" then JoobQ::ErrorCodes.all
    when "pro"   then JoobQPro::ErrorCodes.all
    else              raise "no library ships the #{layer} layer"
    end
  end

  # The codes errors/issued.txt lists (lines starting with `#` are comments).
  def self.issued : Array(String)
    File.read_lines(ISSUED).map(&.strip).reject { |line| line.empty? || line.starts_with?('#') }
  end
end

describe "errors/codes.json" do
  it "exists, parses, is format 1 and declares each layer's ranges as [from, to] pairs, the API's with its overflow" do
    File.exists?(ErrorsRegistrySpec::PATH).should be_true
    doc = ErrorsRegistrySpec.document
    doc["format"].as_i.should eq 1
    doc["ranges"].as_h.keys.sort!.should eq ["api", "joobq", "pro", "sdk"]
    ranges = doc["ranges"].as_h.transform_values(&.as_a.map(&.as_a.map(&.as_s)))
    ranges["joobq"].should eq [["JQ-100", "JQ-599"]]
    ranges["pro"].should eq [["JQ-600", "JQ-799"]]
    ranges["api"].should eq [["JQ-800", "JQ-899"], ["JQ-8000", "JQ-8999"]]
    ranges["sdk"].should eq [["JQ-900", "JQ-999"]]
    ranges.each do |layer, pairs|
      pairs.map { |(from, to)| ErrorsRegistrySpec.number(from)..ErrorsRegistrySpec.number(to) }.should eq ErrorsRegistrySpec::RANGES[layer]
    end
  end

  it "accepts four digits only in the API's and the console's overflow range" do
    ErrorsRegistrySpec.valid?("api", "JQ-801").should be_true
    ErrorsRegistrySpec.valid?("api", "JQ-8000").should be_true
    ErrorsRegistrySpec.valid?("console", "JQ-8999").should be_true
    ErrorsRegistrySpec.valid?("api", "JQ-9000").should be_false
    ErrorsRegistrySpec.valid?("api", "JQ-0801").should be_false
    ErrorsRegistrySpec.valid?("sdk", "JQ-8000").should be_false
    ErrorsRegistrySpec.valid?("sdk", "JQ-1000").should be_false
    ErrorsRegistrySpec.valid?("joobq", "JQ-1000").should be_false
    ErrorsRegistrySpec.valid?("joobq", "JQ-8000").should be_false
    ErrorsRegistrySpec.valid?("pro", "JQ-6000").should be_false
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

  # Where a code is documented: its entry on the error-code page of the documentation. The live `joobq` and `pro` entries
  # are the shard's own (checked below), which wrote `https://joobq.io/errors/<code>` before it moved to this address.
  it "writes codes as JQ-nnn (JQ-nnnn in the API's overflow) and the url as the code's entry on the error-code page" do
    ErrorsRegistrySpec.codes.should_not be_empty
    ErrorsRegistrySpec.codes.each do |entry|
      code = entry["code"].as_s
      ErrorsRegistrySpec.valid?(entry["layer"].as_s, code).should be_true, "#{code} is not a #{entry["layer"]} code"
      allowed = ["https://azutoolkit.org/docs/joobqui/reference/error-codes##{code}"]
      allowed << "https://joobq.io/errors/#{code}" if %w(joobq pro).includes?(entry["layer"].as_s) && !entry["retired"]?
      allowed.should contain(entry["url"].as_s), "#{code} has the url #{entry["url"]}"
    end
  end

  it "has unique codes, sorted by number" do
    codes = ErrorsRegistrySpec.codes.map(&.["code"].as_s)
    codes.should_not be_empty
    codes.uniq.size.should eq codes.size
    codes.should eq codes.sort_by { |code| ErrorsRegistrySpec.number(code) }
  end

  it "keeps every code inside the ranges of its layer" do
    ErrorsRegistrySpec.codes.should_not be_empty
    ErrorsRegistrySpec.codes.each do |entry|
      code = entry["code"].as_s
      layer = entry["layer"].as_s
      ErrorsRegistrySpec::RANGES[layer].any?(&.includes?(ErrorsRegistrySpec.number(code))).should be_true, "#{code} is outside the #{layer} ranges"
    end
  end

  it "never gives a reserved number of the closed range JQ-800..899" do
    given = ErrorsRegistrySpec.codes.map { |entry| ErrorsRegistrySpec.number(entry["code"].as_s) }
    (given & ErrorsRegistrySpec::RESERVED).should be_empty, "JQ-800..899 is closed: a new API or console code takes the next number from JQ-8000"
  end

  it "marks a retired code with the release that retired it" do
    ErrorsRegistrySpec.codes.each do |entry|
      next unless entry.as_h.has_key?("retired")
      entry["retired"].as_s?.to_s.strip.should_not be_empty, "#{entry["code"]} has an empty `retired`"
    end
  end

  describe "errors/issued.txt" do
    it "starts with the append-only rule and lists codes once, in numeric order" do
      File.read_lines(ErrorsRegistrySpec::ISSUED).first.should eq "# append-only: a code once listed is never removed, renumbered or reused"
      issued = ErrorsRegistrySpec.issued
      issued.should_not be_empty
      duplicates = issued.tally.select { |_, count| count > 1 }.keys
      duplicates.should be_empty, "listed more than once: #{duplicates.join(", ")}"
      issued.should eq issued.sort_by { |code| ErrorsRegistrySpec.number(code) }
    end

    it "lists every code of the registry (a new code is added to it in numeric order)" do
      missing = ErrorsRegistrySpec.codes.map(&.["code"].as_s) - ErrorsRegistrySpec.issued
      missing.should be_empty, "codes missing from errors/issued.txt: #{missing.join(", ")}. Add each new code to it, in numeric order (never remove one); " \
                               "a new API or console code takes the next number from JQ-8000 (JQ-800..899 is closed)."
    end

    it "keeps every code it lists in the registry, live or retired" do
      gone = ErrorsRegistrySpec.issued - ErrorsRegistrySpec.codes.map(&.["code"].as_s)
      gone.should be_empty, "issued codes no longer in errors/codes.json: #{gone.join(", ")}. A code is never removed: " \
                            "mark it \"retired\": \"<version>\" instead."
    end
  end

  %w(joobq pro).each do |layer|
    describe "the #{layer} layer" do
      regenerate = "regenerate the registry with script/errors-export --write (a bump of the library that adds or changes a code must be exported)"

      it "is identical to the codes the library ships" do
        registry = ErrorsRegistrySpec.codes.select { |entry| entry["layer"].as_s == layer }
        registry.should_not be_empty, regenerate
        by_code = registry.to_h { |entry| {entry["code"].as_s, entry} }
        ErrorsRegistrySpec.shipped(layer).each do |shipped|
          entry = by_code[shipped.code]?
          entry.should_not be_nil, "#{shipped.code} is shipped by the #{layer} library but missing from errors/codes.json: #{regenerate}"
          next unless entry
          {% for field in %w(code title summary fix url) %}
            entry[{{ field }}].as_s.should eq(shipped.{{ field.id }}), "#{shipped.code} #{ {{ field }} } differs from the library's: #{regenerate}"
          {% end %}
        end
      end

      it "holds no live code the library does not ship, and marks no shipped code retired" do
        shipped = ErrorsRegistrySpec.shipped(layer).map(&.code)
        entries = ErrorsRegistrySpec.codes.select { |entry| entry["layer"].as_s == layer }
        entries.should_not be_empty, regenerate
        live, retired = entries.partition { |entry| !entry.as_h.has_key?("retired") }
        gone = live.map(&.["code"].as_s) - shipped
        gone.should be_empty, "no longer shipped by the #{layer} library: #{gone.join(", ")}. A code is never removed: mark it \"retired\": \"<version>\"."
        (retired.map(&.["code"].as_s) & shipped).should be_empty
      end
    end
  end
end
