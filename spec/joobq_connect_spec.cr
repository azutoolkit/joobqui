require "./spec_helper"
require "../src/services/bootstrap/joobq_connect"
require "../src/services/bootstrap/enrollment"

# The real connector against a stub portal: device code and enrollment token. Only a licence this binary can verify,
# issued for the address the server asked for, is kept; the device code never leaves the process except to the portal.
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

  # Answers each path with the {status, body} given for it (a proc may compute it), and records what it was sent.
  def self.portal(routes : Hash(String, Proc(String, {Int32, String})), & : String, Array({String, JSON::Any}) ->)
    seen = [] of {String, JSON::Any}
    server = HTTP::Server.new do |context|
      body = context.request.body.try(&.gets_to_end) || "{}"
      seen << {context.request.path, JSON.parse(body.presence || "{}")}
      status, answer = routes[context.request.path]?.try(&.call(body)) || {404, %({"error":{"code":"not_found"}})}
      context.response.status_code = status
      context.response.content_type = "application/json"
      context.response.print(answer)
    end
    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen rescue nil }
    begin
      yield "http://127.0.0.1:#{address.port}", seen
    ensure
      server.close
    end
  end

  def self.answer(status : Int32, body : String) : Proc(String, {Int32, String})
    ->(_body : String) { {status, body} }
  end

  def self.error(status : Int32, code : String) : Proc(String, {Int32, String})
    answer(status, {error: {code: code}}.to_json)
  end

  def self.authorization(url : String) : String
    {device_code: "d" * 43, user_code: "WDJB-MJHT", verification_uri: "#{url}/ui/connect", verification_uri_complete: "#{url}/ui/connect?user_code=WDJB-MJHT", expires_in: 600, interval: 5}.to_json
  end
end

alias JC = JoobQConnectSpec

describe JoobQUI::Bootstrap::JoobQConnect do
  seed = Bytes.new(32, 3_u8)

  it "asks for a device code with the address, name, version and installation public key" do
    routes = {} of String => Proc(String, {Int32, String})
    JC.portal(routes) do |url, seen|
      routes["/v1/licensing/device/authorize"] = JC.answer(200, JC.authorization(url))
      connector = JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS, "9.9.9")
      Base64.decode(connector.public_key(seed)).size.should eq(32)
      connector.public_key(seed).should eq(JoobQUI::Licensing::InstallationKey.public_key(seed))
      grant = connector.authorize("https://q.example", "Prod", connector.public_key(seed))
      grant.user_code.should eq("WDJB-MJHT")
      grant.interval.should eq(5)
      grant.inspect.includes?(grant.device_code).should be_false
      sent = seen.first[1]
      sent["origin"].should eq("https://q.example")
      sent["name"].should eq("Prod")
      sent["software_version"].should eq("9.9.9")
      sent["public_key"].should eq(connector.public_key(seed))
      sent.as_h.has_key?("device_code").should be_false
    end
  end

  it "refuses a verification link that points away from the portal" do
    routes = {} of String => Proc(String, {Int32, String})
    JC.portal(routes) do |url, _|
      routes["/v1/licensing/device/authorize"] = JC.answer(200, JC.authorization("https://evil.example"))
      ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) { JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS).authorize("https://q.example", "", "k") }
      ex.code.should eq("license_service_unavailable")
    end
  end

  it "polls: nil while pending, the portal's refusals by code, and a verified licence for the right address" do
    {"slow_down" => 400, "access_denied" => 400, "expired_token" => 400, "invalid_grant" => 400, "paid_license_required" => 402, "deployment_disabled" => 403}.each do |code, status|
      JC.portal({"/v1/licensing/device/token" => JC.error(status, code)}) do |url, _|
        ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) { JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS).poll("d" * 43, "https://q.example") }
        ex.code.should eq(code)
      end
    end
    JC.portal({"/v1/licensing/device/token" => JC.error(400, "authorization_pending")}) do |url, seen|
      JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS).poll("d" * 43, "https://q.example").should be_nil
      seen.first[1]["device_code"].should eq("d" * 43)
    end
    key = JC.licence("https://q.example")
    JC.portal({"/v1/licensing/device/token" => JC.answer(200, {license_key: key, organization_name: "Acme"}.to_json)}) do |url, _|
      connected = JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS).poll("d" * 43, "https://q.example").not_nil!
      connected.license_key.should eq(key)
      connected.organization_name.should eq("Acme")
      connected.tier.should eq("team")
      connected.inspect.includes?(key).should be_false
    end
  end

  it "refuses a licence for another address, one signed by another key, and any when it trusts no key" do
    {JC.licence("https://elsewhere.example") => "license_origin_mismatch", JC.licence("https://q.example", OpenSSL::PKey::RSA.new(2048)) => "untrusted_license_signer"}.each do |key, reason|
      JC.portal({"/v1/licensing/device/token" => JC.answer(200, {license_key: key}.to_json)}) do |url, _|
        ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) { JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS).poll("d" * 43, "https://q.example") }
        ex.code.should eq(reason)
      end
    end
    JC.portal({"/v1/licensing/enroll" => JC.answer(200, {license_key: JC.licence("https://q.example")}.to_json)}) do |url, _|
      ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) { JoobQUI::Bootstrap::JoobQConnect.new(url, nil).enroll("jq_enroll_x", "https://q.example", "", "k") }
      ex.code.should eq("untrusted_license_signer")
    end
  end

  it "enrolls with a token, sending the token only to the portal's enroll route" do
    key = JC.licence("https://q.example")
    JC.portal({"/v1/licensing/enroll" => JC.answer(200, {license_key: key, organization_name: "Acme"}.to_json)}) do |url, seen|
      connector = JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS)
      connector.enroll("jq_enroll_secret", "https://q.example", "Edge", connector.public_key(seed)).license_key.should eq(key)
      seen.size.should eq(1)
      seen.first[0].should eq("/v1/licensing/enroll")
      seen.first[1]["token"].should eq("jq_enroll_secret")
    end
    JC.portal({"/v1/licensing/enroll" => JC.error(401, "invalid_enrollment_token")}) do |url, _|
      ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) { JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS).enroll("jq_enroll_secret", "https://q.example", "", "k") }
      ex.code.should eq("invalid_enrollment_token")
      ex.message.to_s.includes?("jq_enroll_secret").should be_false
    end
    ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) { JoobQUI::Bootstrap::JoobQConnect.new("http://127.0.0.1:1", JC::KEYS).enroll("t", "https://q.example", "", "k") }
    ex.code.should eq("license_service_unavailable")
  end

  it "disconnects with the saved credentials, signed with the installation key, and names a refusal" do
    seed = JoobQUI::Licensing::InstallationKey.generate_seed
    key = JC.licence("https://q.example")
    token = JoobQUI::Licensing::SmartToken.parse?(key, nil, verify: false).not_nil!
    checked = [] of String?
    routes = {} of String => Proc(String, {Int32, String})
    JC.portal(routes) do |url, seen|
      routes["/v1/licensing/self/disable"] = ->(body : String) { {200, "{}"} }
      server_seen = seen
      connector = JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS)
      connector.disconnect(key, seed)
      server_seen.size.should eq(1)
      server_seen.first[0].should eq("/v1/licensing/self/disable")
      checked << nil
    end
    checked.size.should eq(1)
    JC.portal({"/v1/licensing/self/disable" => JC.error(401, "signature_required")}) do |url, _|
      ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) { JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS).disconnect(key, nil) }
      ex.code.should eq("signature_required")
    end
    # The request the portal gets: Basic deployment:secret and a signature over the route and the empty body.
    headers = nil.as(HTTP::Headers?)
    server = HTTP::Server.new do |context|
      headers = context.request.headers
      context.response.content_type = "application/json"
      context.response.print("{}")
    end
    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen rescue nil }
    begin
      JoobQUI::Bootstrap::JoobQConnect.new("http://127.0.0.1:#{address.port}", JC::KEYS).disconnect(key, seed)
    ensure
      server.close
    end
    sent = headers.not_nil!
    sent["Authorization"].should eq("Basic #{Base64.strict_encode("#{token.claims.deployment_id}:#{token.secret}")}")
    # The portal refuses a POST to /v1/* without a JSON content type (415), even with an empty body.
    sent["Content-Type"].should eq("application/json")
    signature = JoobQUI::Licensing::CheckinSignature.new(sent["X-JoobQ-Timestamp"], sent["X-JoobQ-Nonce"], sent["X-JoobQ-Signature"], "/v1/licensing/self/disable", "")
    JoobQUI::Licensing::InstallationKey.refusal(JoobQUI::Licensing::InstallationKey.public_key(seed), token.claims.deployment_id.to_s, "/v1/licensing/self/disable", signature).should be_nil
  end

  it "explains a refused reconnect instead of saying the portal could not be reached" do
    {"deployment_already_connected" => "enrollment token for this exact address", "installation_key_required" => "original data volume", "installation_key_mismatch" => "disable the old server"}.each do |code, hint|
      JC.portal({"/v1/licensing/enroll" => JC.error(code == "installation_key_required" ? 422 : 409, code)}) do |url, _|
        ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) { JoobQUI::Bootstrap::JoobQConnect.new(url, JC::KEYS).enroll("jq_enroll_x", "https://q.example", "", "k") }
        ex.code.should eq(code)
        ex.message.to_s.should contain(hint)
      end
    end
  end

  it "follows the portal's clock once when it refuses a disconnect for the host's clock" do
    seed = JoobQUI::Licensing::InstallationKey.generate_seed
    key = JC.licence("https://q.example")
    token = JoobQUI::Licensing::SmartToken.parse?(key, nil, verify: false).not_nil!
    portal_time = Time.utc + 20.minutes
    attempts = 0
    server = HTTP::Server.new do |context|
      attempts += 1
      h = context.request.headers
      signature = JoobQUI::Licensing::CheckinSignature.new(h["X-JoobQ-Timestamp"]? || "", h["X-JoobQ-Nonce"]? || "", h["X-JoobQ-Signature"]? || "", "/v1/licensing/self/disable", "")
      reason = JoobQUI::Licensing::InstallationKey.refusal(JoobQUI::Licensing::InstallationKey.public_key(seed), token.claims.deployment_id.to_s, "/v1/licensing/self/disable", signature, now: portal_time)
      context.response.headers["Date"] = HTTP.format_time(portal_time)
      context.response.content_type = "application/json"
      if reason
        context.response.status_code = 401
        context.response.print({error: {code: reason}}.to_json)
      else
        context.response.print("{}")
      end
    end
    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen rescue nil }
    begin
      JoobQUI::Bootstrap::JoobQConnect.new("http://127.0.0.1:#{address.port}", JC::KEYS).disconnect(key, seed)
      attempts.should eq(2)
    ensure
      server.close
    end
  end

  it "names how far off the clock is when the portal still refuses it, and does not suggest forcing" do
    seed = JoobQUI::Licensing::InstallationKey.generate_seed
    key = JC.licence("https://q.example")
    attempts = 0
    server = HTTP::Server.new do |context|
      attempts += 1
      # A portal whose clock is 20 minutes ahead and that refuses every signature for the clock anyway.
      context.response.headers["Date"] = HTTP.format_time(Time.utc + 20.minutes)
      context.response.status_code = 401
      context.response.content_type = "application/json"
      context.response.print({error: {code: "signature_clock_skew"}}.to_json)
    end
    address = server.bind_tcp("127.0.0.1", 0)
    spawn { server.listen rescue nil }
    begin
      ex = expect_raises(JoobQUI::Bootstrap::Connector::Refused) do
        JoobQUI::Bootstrap::JoobQConnect.new("http://127.0.0.1:#{address.port}", JC::KEYS).disconnect(key, seed)
      end
      attempts.should eq(2)
      ex.code.should eq("signature_clock_skew")
      ex.message.to_s.should contain("clock is off by about 20 minutes (behind the portal's)")
      ex.message.to_s.should contain("NTP")
      ex.message.to_s.should_not contain("credentials")
      ex.forceable?.should be_false
    ensure
      server.close
    end
    JoobQUI::Bootstrap::JoobQConnect.clock_skew_message(-45.seconds).should contain("about 45 seconds (ahead of")
    JoobQUI::Bootstrap::JoobQConnect.clock_skew_message(nil).should contain("too far from the portal's")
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

describe "Signed check-ins (self-hosted)" do
  key = JC.licence("https://q.example")

  it "signs check-ins with the installation key saved in the bootstrap file, verifiably and once per nonce" do
    seed = JoobQUI::Licensing::InstallationKey.generate_seed
    document = JoobQUI::Bootstrap::Document.new({} of String => String, 1_i64, key, Base64.strict_encode(seed))
    settings = JoobQUI::Licensing::Settings.from_store(document, public_keys: JC::KEYS)
    settings.installation_seed.should eq(seed)
    http = JoobQUI::Licensing::SaaSHTTP.new(settings)
    body = %({"origin":"https://q.example"})
    first = http.checkin_headers("/v1/licensing/heartbeat", body)
    second = http.checkin_headers("/v1/licensing/heartbeat", body)
    first["Authorization"].should start_with("Basic ")
    first["X-JoobQ-Nonce"].should_not eq(second["X-JoobQ-Nonce"])
    signature = JoobQUI::Licensing::CheckinSignature.new(first["X-JoobQ-Timestamp"], first["X-JoobQ-Nonce"], first["X-JoobQ-Signature"], "/v1/licensing/heartbeat", body)
    public_key = JoobQUI::Licensing::InstallationKey.public_key(seed)
    JoobQUI::Licensing::InstallationKey.refusal(public_key, settings.client_id.to_s, "/v1/licensing/heartbeat", signature).should be_nil
    JoobQUI::Licensing::InstallationKey.refusal(public_key, settings.client_id.to_s, "/v1/licensing/heartbeat", signature.copy_with(body: "{}")).should eq("signature_invalid")
    JoobQUI::Licensing::InstallationKey.refusal(public_key, UUID.random.to_s, "/v1/licensing/heartbeat", signature).should eq("signature_invalid")
  end

  it "signs nothing for a server connected by an older version (no key saved): Basic alone" do
    settings = JoobQUI::Licensing::Settings.from_store(JoobQUI::Bootstrap::Document.new({} of String => String, 1_i64, key), public_keys: JC::KEYS)
    settings.installation_seed.should be_nil
    headers = JoobQUI::Licensing::SaaSHTTP.new(settings).checkin_headers("/v1/licensing/heartbeat", "{}")
    headers["X-JoobQ-Signature"]?.should be_nil
    headers["Authorization"].should start_with("Basic ")
  end

  it "uses the portal's clock after the portal said the host's is off" do
    seed = JoobQUI::Licensing::InstallationKey.generate_seed
    settings = JoobQUI::Licensing::Settings.from_store(JoobQUI::Bootstrap::Document.new({} of String => String, 1_i64, key, Base64.strict_encode(seed)), public_keys: JC::KEYS)
    http = JoobQUI::Licensing::SaaSHTTP.new(settings)
    ahead = Time.utc + 20.minutes
    http.follow_portal_clock(ahead)
    signed = http.checkin_headers("/v1/licensing/heartbeat", "{}")["X-JoobQ-Timestamp"].to_i64
    signed.should be_close(ahead.to_unix, 2)
    sig = JoobQUI::Licensing::CheckinSignature.new(signed.to_s, "a" * 32, "x", "/v1/licensing/heartbeat", "{}")
    JoobQUI::Licensing::InstallationKey.refusal(JoobQUI::Licensing::InstallationKey.public_key(seed), settings.client_id.to_s, "/v1/licensing/heartbeat", sig).should eq("signature_clock_skew")
  end
end
