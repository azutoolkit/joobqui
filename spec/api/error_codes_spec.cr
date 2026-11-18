require "./support"

# Slice C of the JQ-xxx error codes: every API/gateway/console error code (`error.code`, a string such as
# `unauthenticated`) has one JQ-8xx entry in errors/codes.json, whose `api_code` is that string. The registry is the
# single source of the mapping; `Api::ErrorCodes` reads it and the error envelope carries `jq_code` and `docs_url`.
module ErrorCodesSpec
  REGISTRY = File.expand_path("../../errors/codes.json", __DIR__)
  ROOT     = File.expand_path("../..", __DIR__)

  SOURCE_GLOBS = [
    "src/services/api/**/*.cr",
    "src/endpoints/api/**/*.cr",
    "src/handlers/api/**/*.cr",
    "src/requests/api/**/*.cr",
    "src/responses/api/**/*.cr",
    "src/handlers/licensed_gate.cr",
  ]

  # `code: "x"`, `Api.error(422, "x"`, `Failure.new(402, "x"` (and so `super(..., code: "x")`).
  LITERAL = /(?:\bcode: |\bApi\.error\(\s*\d+,\s*|\bFailure\.new\(\s*\d+,\s*)"([a-z][a-z0-9_]*)"/

  def self.entries : Array(JSON::Any)
    JSON.parse(File.read(REGISTRY))["codes"].as_a.select(&.["api_code"]?)
  end

  def self.source_files : Array(String)
    SOURCE_GLOBS.flat_map { |glob| Dir.glob(File.join(ROOT, glob)) }.uniq!.sort!
  end

  def self.source : String
    source_files.map { |path| File.read(path) }.join("\n")
  end

  # Every string literal the source uses as an API error code.
  def self.used_codes : Array(String)
    source.scan(LITERAL).map { |match| match[1] }.uniq!.sort!
  end

  def self.number(code : String) : Int32
    code[3..].to_i
  end

  def self.reply_codes(reply : ApiSpec::Reply) : {String, String?, String?}
    error = reply["error"]
    {error["code"].as_s, error["jq_code"]?.try(&.as_s?), error["docs_url"]?.try(&.as_s?)}
  end

  def self.carries_its_jq_code(reply : ApiSpec::Reply) : Nil
    code, jq_code, docs_url = reply_codes(reply)
    expected = JoobQUI::Api::ErrorCodes.jq(code)
    expected.should_not be_nil, "the registry has no JQ code for the API code #{code.inspect}"
    jq_code.should eq expected
    docs_url.should eq "https://joobq.io/errors/#{expected}"
  end
end

describe JoobQUI::Api::ErrorCodes do
  it "maps an API string code to its JQ-8xx code, as errors/codes.json says" do
    jq = JoobQUI::Api::ErrorCodes.jq("unauthenticated")

    jq.should_not be_nil
    jq.to_s.should match(/\AJQ-8\d\d\z/)
    entry = ErrorCodesSpec.entries.find { |e| e["api_code"].as_s == "unauthenticated" }
    entry.should_not be_nil
    entry.not_nil!["code"].as_s.should eq jq
  end

  it "has no JQ code for an unknown API code" do
    JoobQUI::Api::ErrorCodes.jq("no_such_code").should be_nil
  end

  it "builds the documentation address from a JQ code" do
    JoobQUI::Api::ErrorCodes.docs_url("JQ-801").should eq "https://joobq.io/errors/JQ-801"
  end
end

describe "the error envelope's jq_code and docs_url" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "adds them after the string code on a 401, and keeps the code unchanged" do
    reply = ApiSpec.get("/api/v1/queues", headers: {} of String => String)

    reply.status.should eq 401
    reply["error"]["code"].as_s.should eq "unauthenticated"
    jq_code = JoobQUI::Api::ErrorCodes.jq("unauthenticated").not_nil!
    reply["error"]["jq_code"].as_s.should eq jq_code
    reply["error"]["docs_url"].as_s.should eq "https://joobq.io/errors/" + jq_code
    reply["error"].as_h.keys.first.should eq "code"
    reply["error"]["request_id"].as_s.should_not be_empty
  end

  it "carries them on an unknown route (404)" do
    reply = ApiSpec.get("/api/v1/nope")

    reply.status.should eq 404
    reply["error"]["code"].as_s.should eq "not_found"
    ErrorCodesSpec.carries_its_jq_code(reply)
  end

  it "carries them on the wrong method (405)" do
    reply = ApiSpec.call("DELETE", "/api/v1/queues")

    reply.status.should eq 405
    ErrorCodesSpec.carries_its_jq_code(reply)
  end

  it "carries them on a validation failure (422 invalid_request)" do
    reply = ApiSpec.call("POST", "/api/v1/session", "{}", headers: {} of String => String)

    reply.status.should eq 422
    reply["error"]["code"].as_s.should eq "invalid_request"
    ErrorCodesSpec.carries_its_jq_code(reply)
  end
end

describe "the registry's API and console codes" do
  it "has an entry, in the 8xx range, for every string literal the source uses as an API error code" do
    registered = ErrorCodesSpec.entries.map { |e| e["api_code"].as_s }
    missing = ErrorCodesSpec.used_codes - registered

    missing.should be_empty, "API error codes without a registry entry: #{missing.join(", ")}. " \
                             "Add them to errors/codes.json in the 8xx range (layer \"api\" or \"console\", with an \"api_code\")."
  end

  it "keeps every api_code unique" do
    codes = ErrorCodesSpec.entries.map { |e| e["api_code"].as_s }

    codes.should_not be_empty
    (codes.tally.select { |_, count| count > 1 }.keys).should be_empty
  end

  it "keeps every entry's code in 800..899, on the api or console layer" do
    ErrorCodesSpec.entries.should_not be_empty
    ErrorCodesSpec.entries.each do |entry|
      code = entry["code"].as_s
      ["api", "console"].should contain(entry["layer"].as_s)
      (800..899).should contain(ErrorCodesSpec.number(code)), "#{code} (api_code #{entry["api_code"]}) is outside 800..899"
    end
  end

  it "has no stale entry: every api_code still appears in the source" do
    source = ErrorCodesSpec.source
    stale = ErrorCodesSpec.entries.map { |e| e["api_code"].as_s }.reject { |code| source.includes?(%("#{code}")) }

    stale.should be_empty, "registry entries whose api_code is no longer in the source: #{stale.join(", ")}"
  end
end
