require "./spec_helper"
require "../src/services/bootstrap/joobq_connect"

# The real connector against a stub portal: the code goes out with the verifier, and only a licence this binary can
# verify, issued for the address the admin chose, is kept.
module JoobQConnectSpec
  alias L = JoobQUI::Licensing
  RSA  = OpenSSL::PKey::RSA.new(2048)
  KEYS = {"spec" => RSA.public_key.to_pem}

  def self.licence(origin : String, key : OpenSSL::PKey::RSA = RSA) : String
    claims = L::EntitlementClaims.new(iss: "https://portal.example", org: UUID.random.to_s, cid: UUID.random.to_s,
      origin: origin, tier: "team", max_users: 5, max_deployments: 1, sso_allowed: false,
      iat: Time.utc.to_unix, exp: (Time.utc + 30.days).to_unix)
    L::SmartToken.mint(claims, "a" * 64, key.to_pem)
  end

  # Answers POST /v1/licensing/enrollments/token with *status* and *body*, and records what it was sent.
  def self.portal(status : Int32, body : String, & : String, Array(JSON::Any) ->)
    seen = [] of JSON::Any
    server = HTTP::Server.new do |context|
      seen << JSON.parse(context.request.body.try(&.gets_to_end) || "{}") if context.request.path == "/v1/licensing/enrollments/token"
      context.response.status_code = status
      context.response.content_type = "application/json"
      context.response.print(body)
    end
    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen rescue nil }
    begin
      yield "http://127.0.0.1:#{address.port}", seen
    ensure
      server.close
    end
  end
end

alias JC = JoobQConnectSpec

describe JoobQUI::Bootstrap::JoobQConnect do
  code = "c" * 43

  it "sends the browser to the portal's connect page with a PKCE challenge, never the verifier" do
    connector = JoobQUI::Bootstrap::JoobQConnect.new("https://portal.example", JC::KEYS)
    started = connector.start("https://q.example", "Prod")
    uri = URI.parse(started.url)
    uri.path.should eq("/ui/connect")
    params = uri.query_params
    params["origin"].should eq("https://q.example")
    params["state"].should eq(started.state)
    params["challenge"].should eq(Base64.urlsafe_encode(Digest::SHA256.digest(started.verifier), padding: false))
    started.url.includes?(started.verifier).should be_false
    started.inspect.includes?(started.verifier).should be_false
  end

  it "keeps a licence it verifies, issued for the chosen address, and sends the verifier with the code" do
    key = JC.licence("https://q.example")
    JC.portal(200, {license_key: key}.to_json) do |url, seen|
      connected = JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS).finish(code, "v" * 64, "https://q.example")
      connected.license_key.should eq(key)
      connected.tier.should eq("team")
      connected.inspect.includes?(key).should be_false
      seen.first["code"].should eq(code)
      seen.first["code_verifier"].should eq("v" * 64)
    end
  end

  it "refuses a licence for another address, one signed by another key, and any when it trusts no key" do
    JC.portal(200, {license_key: JC.licence("https://elsewhere.example")}.to_json) do |url, _|
      expect_raises(JoobQUI::Bootstrap::Connector::Refused, "another address") { JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS).finish(code, "v" * 64, "https://q.example") }
    end
    JC.portal(200, {license_key: JC.licence("https://q.example", OpenSSL::PKey::RSA.new(2048))}.to_json) do |url, _|
      ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) { JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS).finish(code, "v" * 64, "https://q.example") }
      ex.code.should eq("untrusted_license_signer")
    end
    JC.portal(200, {license_key: JC.licence("https://q.example")}.to_json) do |url, _|
      ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) { JoobQUI::Bootstrap::JoobQConnect.new(url, nil).finish(code, "v" * 64, "https://q.example") }
      ex.code.should eq("untrusted_license_signer")
    end
  end

  it "names the portal's refusals, and refuses a malformed code without asking" do
    {400 => "invalid_enrollment_code", 402 => "paid_license_required", 500 => "license_service_unavailable"}.each do |status, reason|
      JC.portal(status, "{}") do |url, _|
        ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) { JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS).finish(code, "v" * 64, "https://q.example") }
        ex.code.should eq(reason)
      end
    end
    JC.portal(200, "{}") do |url, seen|
      ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) { JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS).finish("bad code", "v" * 64, "https://q.example") }
      ex.code.should eq("invalid_enrollment_code")
      seen.should be_empty
    end
    ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) { JoobQUI::Bootstrap::JoobQConnect.new("http://127.0.0.1:1", JC::KEYS).finish(code, "v" * 64, "https://q.example") }
    ex.code.should eq("license_service_unavailable")
  end

  it "describes a saved licence only when it can verify it" do
    connector = JoobQUI::Bootstrap::JoobQConnect.new("https://portal.example", JC::KEYS)
    connector.describe(JC.licence("https://q.example")).not_nil!.origin.should eq("https://q.example")
    connector.describe(JC.licence("https://q.example", OpenSSL::PKey::RSA.new(2048))).should be_nil
    JoobQUI::Bootstrap::JoobQConnect.new("https://portal.example", nil).describe(JC.licence("https://q.example")).should be_nil
  end

  it "uses the compiled-in portal unless this build may override it" do
    JoobQUI::Bootstrap::JoobQConnect.portal({"JOOBQUI_PORTAL_URL" => "https://dev.example/"}).should eq(
      JoobQUI::Licensing::TrustedKeys::OVERRIDE_ALLOWED ? "https://dev.example" : "https://app.joobq.io")
    JoobQUI::Bootstrap::JoobQConnect.portal({} of String => String).should eq("https://app.joobq.io")
  end
end
