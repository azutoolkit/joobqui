require "./support"

# Slice C of the JQ-xxx error codes: every API/gateway/console error code (`error.code`, a string such as
# `unauthenticated`) has one JQ-8xx entry (JQ-8xxx once JQ-800..899 is full) in errors/codes.json, whose `api_code` is that string. The registry is the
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
    # Read only for their codes: the licence client's failures reach the gate's envelope, the connector's refusals and
    # the settings' own refusals reach the Settings API (`Resources::ServerSettings#translate`).
    "src/services/licensing/client.cr",
    "src/services/bootstrap/connect*.cr",
    "src/services/bootstrap/joobq_connect.cr",
    "src/services/settings/admin.cr",
  ]

  # Codes customers can receive that no scanned file spells in a literal form, each with the file that does spell it
  # (checked, so a comment here cannot outlive the code). Each is registered in errors/codes.json. The Azu ones are
  # written through the envelope `AzuAuth.configure` turns on (invalid_json and validation_failed are Azu's own body
  # check, which the API's `Contract` normally answers first with invalid_request).
  ELSEWHERE = {
    "unsupported_media_type"  => "lib/azu/src/azu/response.cr",
    "internal_server_error"   => "lib/azu/src/azu/response.cr",
    "invalid_json"            => "lib/azu/src/azu/hygiene.cr",
    "validation_failed"       => "lib/azu/src/azu/hygiene.cr",
    "temporarily_unavailable" => "lib/azu/src/azu/handler/authentication.cr",
    "csrf"                    => "src/initializers/azu.cr",
    "mfa_enrolment_required"  => "src/initializers/azu.cr",
    "sso_refused"             => "src/initializers/api.cr",
    "setup_invalid"           => "src/services/bootstrap/setup_server.cr",
    # Reached only while a reconnect polls the portal: the licence card shows them as the reconnect's `error`.
    "deployment_already_connected" => "src/services/bootstrap/joobq_connect.cr",
    "installation_key_required"    => "src/services/bootstrap/joobq_connect.cr",
    "installation_key_mismatch"    => "src/services/bootstrap/joobq_connect.cr",
    # The licence portal's sign-up (the control plane answers `error.code` without a jq_code, like its other codes).
    "terms_not_accepted" => "src/services/control_plane/password_login.cr",
  }

  # Api error classes whose constructor takes the message first and the code second (`Forbidden.new("msg", "code")`).
  API_ERRORS = %w[Unauthenticated Forbidden NotFound MethodNotAllowed Conflict PayloadTooLarge Invalid BatchMemberUnique
    UpgradeRequired TooManyRequests Unavailable ProRequired].join("|")

  # The literal forms of an error code: `code: "x"` (and so `super(..., code: "x")`), a default `code : String = "x"`,
  # `Api.error(422, "x"`, `Failure.new(402, "x"` and a Failure's `super(426, "x"`, an Api error's positional code
  # `Forbidden.new("message", "x"`, and the code-first `Refused.new("x", ...` / `Unavailable.new("x", ...` of the
  # connector and the settings.
  LITERAL = Regex.new(%q[(?:\bcode: |\bcode : String = |\bApi\.error\(\s*\d+,\s*|\b(?:Failure\.new|super)\(\s*\d+,\s*|] +
                      %q[\b(?:Api::)?(?:] + API_ERRORS + %q[)\.new\(\s*"(?:[^"\\]|\\.)*",\s*|] +
                      %q[\b(?:Refused|Unavailable)\.new\(\s*(?="[a-z][a-z0-9_]*",))"([a-z][a-z0-9_]*)"])

  # The API code each portal refusal is answered with on the Settings API (any other portal code: license_service_unavailable).
  PORTAL = JoobQUI::Api::Resources::ServerSettings::PORTAL_CODES

  def self.entries : Array(JSON::Any)
    JSON.parse(File.read(REGISTRY))["codes"].as_a.select(&.["api_code"]?)
  end

  def self.source_files : Array(String)
    SOURCE_GLOBS.flat_map { |glob| Dir.glob(File.join(ROOT, glob)) }.uniq!.sort!
  end

  def self.source : String
    source_files.map { |path| File.read(path) }.join("\n")
  end

  # Every code the source spells in a literal form.
  def self.literal_codes(text : String = source) : Array(String)
    text.scan(LITERAL).map { |match| match[1] }.uniq!.sort!
  end

  # Every code an API answer can carry from the scanned source: its literals and the codes portal refusals become.
  def self.used_codes : Array(String)
    (literal_codes + PORTAL.values).uniq!.sort!
  end

  # Whether *code* is in the API's ranges: JQ-800..899 (closed) or its four-digit overflow JQ-8000..8999.
  def self.api_range?(code : String) : Bool
    /\AJQ-[1-9]\d{2,3}\z/.matches?(code) && ((800..899).includes?(number(code)) || (8000..8999).includes?(number(code)))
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
  it "maps an API string code to its JQ-8xx or JQ-8xxx code, as errors/codes.json says" do
    jq = JoobQUI::Api::ErrorCodes.jq("unauthenticated")

    jq.should_not be_nil
    jq.to_s.should match(/\AJQ-8\d{2,3}\z/)
    entry = ErrorCodesSpec.entries.find { |e| e["api_code"].as_s == "unauthenticated" }
    entry.should_not be_nil
    entry.not_nil!["code"].as_s.should eq jq
  end

  it "has no JQ code for an unknown API code" do
    JoobQUI::Api::ErrorCodes.jq("no_such_code").should be_nil
  end

  it "builds the documentation address from a JQ code" do
    JoobQUI::Api::ErrorCodes.docs_url("JQ-801").should eq "https://joobq.io/errors/JQ-801"
    JoobQUI::Api::ErrorCodes.docs_url("JQ-8000").should eq "https://joobq.io/errors/JQ-8000"
  end

  it "maps a code of the four-digit overflow like any other" do
    entry = ErrorCodesSpec.entries.find { |e| e["code"].as_s.size == 7 }
    entry.should_not be_nil, "the registry has no JQ-8xxx entry yet"
    entry = entry.not_nil!
    JoobQUI::Api::ErrorCodes.jq(entry["api_code"].as_s).should eq entry["code"].as_s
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
                             "Add them to errors/codes.json with the next number from JQ-8000 (JQ-800..899 is closed; layer " \
                             "\"api\" or \"console\", with an \"api_code\"), and append the code to errors/issued.txt."
  end

  it "keeps every api_code unique" do
    codes = ErrorCodesSpec.entries.map { |e| e["api_code"].as_s }

    codes.should_not be_empty
    (codes.tally.select { |_, count| count > 1 }.keys).should be_empty
  end

  it "keeps every entry's code in 800..899 or 8000..8999, on the api or console layer" do
    ErrorCodesSpec.entries.should_not be_empty
    ErrorCodesSpec.entries.each do |entry|
      code = entry["code"].as_s
      ["api", "console"].should contain(entry["layer"].as_s)
      ErrorCodesSpec.api_range?(code).should be_true, "#{code} (api_code #{entry["api_code"]}) is outside 800..899 and 8000..8999"
    end
  end

  it "takes JQ-8000 as an API code and refuses the API range's neighbours" do
    ErrorCodesSpec.api_range?("JQ-8000").should be_true
    ErrorCodesSpec.api_range?("JQ-899").should be_true
    ErrorCodesSpec.api_range?("JQ-900").should be_false
    ErrorCodesSpec.api_range?("JQ-9000").should be_false
    ErrorCodesSpec.api_range?("JQ-1000").should be_false
    ErrorCodesSpec.api_range?("JQ-0801").should be_false
  end

  it "finds a code passed positionally after the message, and a code-first refusal" do
    sample = %(raise Forbidden.new("Task lease belongs to another worker", "lease_owner_mismatch")\n) +
             %(raise Refused.new("untrusted_license_signer", "The licence could not be verified.")\n) +
             %(raise Rejected.new("claims", "issuer")\n)

    ErrorCodesSpec.literal_codes(sample).should eq ["lease_owner_mismatch", "untrusted_license_signer"]
    ErrorCodesSpec.literal_codes.should contain("lease_owner_mismatch")
    ErrorCodesSpec.literal_codes.should contain("secrets_key_required")
    ErrorCodesSpec.literal_codes.should contain("remote_deadline_exceeded")
  end

  it "registers every code a portal refusal keeps on the Settings API" do
    missing = ErrorCodesSpec::PORTAL.values - ErrorCodesSpec.entries.map { |e| e["api_code"].as_s }

    missing.should be_empty, "portal codes without a registry entry: #{missing.join(", ")}"
  end

  it "has no stale entry: every live api_code is still spelled in a literal form (or comes from ELSEWHERE)" do
    used = ErrorCodesSpec.used_codes
    stale = ErrorCodesSpec.entries.reject(&.["retired"]?).map { |e| e["api_code"].as_s }
      .reject { |code| ErrorCodesSpec::ELSEWHERE.has_key?(code) || used.includes?(code) }

    stale.should be_empty, "registry entries whose api_code is no longer in the source: #{stale.join(", ")}"
  end

  it "registers every code in ELSEWHERE" do
    missing = ErrorCodesSpec::ELSEWHERE.keys - ErrorCodesSpec.entries.map { |e| e["api_code"].as_s }

    missing.should be_empty, "ELSEWHERE names codes the registry lacks: #{missing.join(", ")}"
  end

  it "keeps ELSEWHERE to codes the scanned source does not spell (move a code out once it does)" do
    spelled = ErrorCodesSpec::ELSEWHERE.keys & ErrorCodesSpec.used_codes

    spelled.should be_empty, "ELSEWHERE codes now found in the scanned source, so the list is stale: #{spelled.join(", ")}"
  end

  it "keeps each ELSEWHERE code in the file it names" do
    ErrorCodesSpec::ELSEWHERE.each do |code, path|
      file = File.join(ErrorCodesSpec::ROOT, path)
      File.exists?(file).should be_true, "#{path} (named for #{code}) does not exist"
      File.read(file).should contain(%("#{code}")), "#{path} no longer spells #{code}"
    end
  end
end

describe "the envelope outside the API" do
  it "has no jq_code under a configuration that does not ask for it (the control plane's, Azu's default)" do
    Azu::ErrorEnvelopeConfiguration.new.jq_codes?.should be_false
    Azu::CONFIG.error_envelope.jq_codes?.should be_false

    body = JoobQUI::Api.error(401, "unauthenticated", "Sign in required.").envelope_json

    body.should_not contain("jq_code")
    body.should_not contain("docs_url")
  end
end

describe "the codes that come from elsewhere" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "answers 415 unsupported_media_type to a body that is not JSON" do
    headers = ApiSpec::HEADER.merge({"Content-Type" => "text/plain"})
    request = HTTP::Request.new("POST", "/api/v1/session", HTTP::Headers.new, "user=a")
    headers.each { |k, v| request.headers[k] = v }
    request.headers["X-Requested-With"] = "joobqui"
    io = IO::Memory.new
    response = HTTP::Server::Response.new(io)
    ApiSpec.server.handler.call(HTTP::Server::Context.new(request, response))
    response.close
    parsed = HTTP::Client::Response.from_io(IO::Memory.new(io.to_s))
    reply = ApiSpec::Reply.new(parsed.status_code, parsed.headers, parsed.body)

    reply.status.should eq 415
    reply["error"]["code"].as_s.should eq "unsupported_media_type"
    ErrorCodesSpec.carries_its_jq_code(reply)
  end

  it "answers 403 csrf to a cookie call without the header" do
    reply = ApiSpec.call("POST", "/api/v1/session", "{}", headers: {} of String => String, csrf: false)

    reply.status.should eq 403
    reply["error"]["code"].as_s.should eq "csrf"
    ErrorCodesSpec.carries_its_jq_code(reply)
  end
end
