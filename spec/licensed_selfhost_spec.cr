require "spec"
require "log/spec"
require "./api/route_support"
require "../src/services/api"
require "../src/cli/control_plane_cli"
require "azu/testing"

module LicensedSelfhostSpec
  alias L = JoobQUI::Licensing

  def self.settings(issuer = "https://issuer.example") : JoobQUI::Identity::Settings
    default = JoobQUI::Identity::Settings.default
    JoobQUI::Identity::Settings.new({
      "JOOBQUI_AUTH_MODE"        => "authly",
      "JOOBQUI_AUTH_ISSUER"      => issuer,
      "JOOBQUI_AUTH_KEY_ID"      => default.key_id,
      "JOOBQUI_AUTH_SIGNING_KEY" => default.signing_key,
      "JOOBQUI_AUTH_PUBLIC_KEYS" => default.public_keys.to_json,
    })
  end

  # The pinned verification key ring: the control plane's identity public keys, the same keys that sign the issuer's
  # assertions. Self-hosted verifies against these, never against JWKS fetched from the issuer URL.
  def self.public_keys(issuer = "https://issuer.example") : Hash(String, String)
    settings(issuer).public_keys
  end

  def self.issue_jwt(identity : L::Identity, issuer = "https://issuer.example") : String
    settings(issuer).configure(Authly.config)
    now = Time.utc.to_unix
    payload = {
      "iss"     => issuer,
      "sub"     => "account:#{identity.subject}",
      "aud"     => "#{issuer}/deployments/#{identity.deployment_id}",
      "cid"     => identity.deployment_id.to_s,
      "org"     => identity.organization_id.to_s,
      "role"    => identity.role,
      "purpose" => "deployments/#{identity.deployment_id}",
      "scope"   => "openid profile role:#{identity.role}",
      "jti"     => UUID.random.to_s,
      "iat"     => now,
      "nbf"     => now,
      "exp"     => identity.expires_at,
    } of String => String | Int64 | Float64 | Bool
    Authly.jwt_encode(payload)
  end

  class Remote < L::RemoteIdentity
    property active = true
    property failed = false
    property role = "operator"
    getter revocations = 0
    getter organization_id = UUID.random
    getter deployment_id = UUID.random
    getter token = "a" * 64

    def exchange(code : String, verifier : String) : String
      token
    end

    def identity(token : String) : L::Identity?
      raise L::Failure.new(503, "license_service_unavailable") if failed
      return nil unless active && token == @token
      L::Identity.new("42", organization_id, deployment_id, "Shared user", role, (Time.utc + 1.hour).to_unix)
    end

    def revoke(token : String) : Nil
      @revocations += 1
      @active = false
    end
  end

  class Endpoint
    include Azu::Routable
    getter calls = 0

    def call(context : ::HTTP::Server::Context)
      @calls += 1
      context.response.content_type = "application/json"
      context.response << "{}"
    end
  end

  class HTTP < L::LicenseHTTP
    property active = true
    property failed = false
    property forged_jwks = false
    property identity : L::Identity
    getter calls = 0

    def initialize(@identity); end

    def get(path : String) : JSON::Any
      raise L::Failure.new(503, "license_service_unavailable") if failed
      return JSON.parse(%({"keys":[]})) if forged_jwks
      JSON.parse({"keys" => Authly::JWKS.new.keys}.to_json)
    end

    def post(path : String, params : URI::Params) : JSON::Any
      @calls += 1
      raise L::Failure.new(503, "license_service_unavailable") if failed
      JSON.parse({active: active, identity: identity}.to_json)
    end
  end

  # A licensed gate in front of *endpoint* at `/api/v1/sdk/probe`, with a verified licence.
  def self.sdk_client(endpoint : Endpoint = Endpoint.new) : Azu::Testing::Client
    remote = Remote.new
    rsa = OpenSSL::PKey::RSA.new(2048)
    claims = L::EntitlementClaims.new(iss: "https://issuer.example", org: remote.organization_id.to_s, cid: remote.deployment_id.to_s,
      origin: "https://queues.example", tier: "team", max_users: 5, max_deployments: 1, sso_allowed: false,
      iat: Time.utc.to_unix, exp: (Time.utc + 30.days).to_unix)
    keys = {"test" => rsa.public_key.to_pem}
    settings = L::Settings.from_store(JoobQUI::Bootstrap::Document.new({} of String => String, license: L::SmartToken.mint(claims, "a" * 64, rsa.to_pem)), public_keys: keys)
    app = Azu::App.new
    app.router.get("/api/v1/sdk/probe", endpoint)
    Azu::Testing::Client.new(app, [L::LicensedGate.new(settings, L::DeploymentVerifier.new(settings, public_keys: keys), remote)] of ::HTTP::Handler)
  end
end

alias LS = LicensedSelfhostSpec

describe "Mandatory shared login and license enforcement" do
  it "rejects missing or unsafe production settings and redacts the instance secret" do
    expect_raises(LS::L::Failure, "license_not_connected") { LS::L::Settings.from_store(nil, {} of String => String) }
    expect_raises(LS::L::Failure) { LS::L::Settings.new("http://issuer.example", "https://queues.example", UUID.random, UUID.random, "b" * 64) }
    settings = LS::L::Settings.new("https://issuer.example", "https://queues.example", UUID.random, UUID.random, "b" * 64)
    settings.inspect.should_not contain("b" * 64)
    start = LS::L::LoginState.new(settings)
    url, cookie = start.start
    params = URI.parse(url).query_params
    verifier = start.finish(cookie, params["state"])
    Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false).should eq(params["challenge"])
    expect_raises(LS::L::Failure) { start.finish(cookie, "wrong-state") }
    expect_raises(LS::L::Failure) { start.finish(cookie + "x", params["state"]) }
    other = LS::L::Settings.new(settings.issuer, settings.origin, UUID.random, UUID.random, "b" * 64)
    expect_raises(LS::L::Failure) { LS::L::LoginState.new(other).finish(cookie, params["state"]) }
  end

  it "asks the portal once about a credential it says is not active, however often it is presented" do
    remote = LS::Remote.new
    settings = LS::L::Settings.new("https://issuer.example", "https://queues.example", remote.organization_id, remote.deployment_id, "b" * 64)
    http = LS::HTTP.new(remote.identity(remote.token).not_nil!)
    http.active = false
    reader = LS::L::SaaSIdentity.new(settings, http, public_keys: LS.public_keys)
    stranger = Random::Secure.hex(32) # well formed, unknown to the portal: what anyone can put in a joobqui.saas cookie
    5.times { reader.identity(stranger).should be_nil }
    http.calls.should eq(1)
    reader.identity(Random::Secure.hex(32)).should be_nil
    http.calls.should eq(2)
    # A refusal that is not a verdict (the portal unreachable) is not remembered.
    http.failed = true
    other = Random::Secure.hex(32)
    2.times { expect_raises(LS::L::Failure) { reader.identity(other) } }
    http.calls.should eq(4)
  end

  it "verifies Authly RS256 JWTs against JWKS and binds paid assertions to issuer, deployment, subject and expiry" do
    remote = LS::Remote.new
    identity = remote.identity(remote.token).not_nil!
    settings = LS::L::Settings.new("https://issuer.example", "https://queues.example", remote.organization_id, remote.deployment_id, "b" * 64)
    http = LS::HTTP.new(identity)
    reader = LS::L::SaaSIdentity.new(settings, http, public_keys: LS.public_keys)
    jwt = LS.issue_jwt(identity)
    reader.identity(jwt).not_nil!.role.should eq("operator")

    wrong_issuer = LS::L::Settings.new("https://fake-licensing.example", "https://queues.example", remote.organization_id, remote.deployment_id, "b" * 64)
    expect_raises(LS::L::Failure) { LS::L::SaaSIdentity.new(wrong_issuer, http, public_keys: LS.public_keys).identity(jwt) }

    wrong_deployment = LS::L::Settings.new("https://issuer.example", "https://queues.example", remote.organization_id, UUID.random, "b" * 64)
    expect_raises(LS::L::Failure) { LS::L::SaaSIdentity.new(wrong_deployment, http, public_keys: LS.public_keys).identity(jwt) }

    expired = LS::L::Identity.new("42", remote.organization_id, remote.deployment_id, "Shared user", "operator", Time.utc.to_unix - 10)
    expect_raises(LS::L::Failure) { LS::L::SaaSIdentity.new(settings, http, public_keys: LS.public_keys).identity(LS.issue_jwt(expired)) }

    parts = jwt.split('.')
    header = Base64.urlsafe_encode({alg: "none", typ: "JWT"}.to_json, padding: false)
    expect_raises(LS::L::Failure) { LS::L::SaaSIdentity.new(settings, http, public_keys: LS.public_keys).identity("#{header}.#{parts[1]}.#{parts[2]}") }

    claims = JSON.parse(Base64.decode_string(parts[1].tr("-_", "+/") + "=" * ((4 - parts[1].size % 4) % 4)))
    claims.as_h["sub"] = JSON::Any.new("account:999")
    changed = Base64.urlsafe_encode(claims.to_json, padding: false)
    expect_raises(LS::L::Failure) { LS::L::SaaSIdentity.new(settings, http, public_keys: LS.public_keys).identity("#{parts[0]}.#{changed}.#{parts[2]}") }

    mismatched_subject = LS::L::Identity.new("999", remote.organization_id, remote.deployment_id, "Shared user", "operator", (Time.utc + 1.hour).to_unix)
    expect_raises(LS::L::Failure) { LS::L::SaaSIdentity.new(settings, LS::HTTP.new(mismatched_subject), public_keys: LS.public_keys).identity(jwt) }

    LS::L.origin("HTTPS://Queues.Example:443/").should eq("https://queues.example")
  end

  it "cannot authorize operations, metrics or streams with legacy cookies, passwords or environment tokens" do
    remote = LS::Remote.new
    settings = LS::L::Settings.new("https://issuer.example", "https://queues.example", remote.organization_id, remote.deployment_id, "b" * 64)
    auth = LS::L::LicensedAuthenticator.new(remote)
    app = Azu::App.new
    endpoint = LS::Endpoint.new
    %w[/api/v1/queues /api/v1/stream /api/v1/export/jobs /metrics].each { |path| app.router.get(path, endpoint) }
    app.router.post("/api/v1/session", endpoint)
    app.router.get("/api/v1/capabilities", endpoint)
    client = Azu::Testing::Client.new(app, [LS::L::LicensedGate.new(settings, remote, auth)] of HTTP::Handler)
    begin
      headers = HTTP::Headers{"Authorization" => "Bearer legacy-environment-token", "Cookie" => "joobqui.session=old-local-session"}
      %w[/api/v1/queues /api/v1/stream /api/v1/export/jobs /metrics].each { |path| client.get(path, headers: headers).status_code.should eq(401) }
      client.post("/api/v1/session", headers: HTTP::Headers{"Content-Type" => "application/json"}, body: %({"user":"admin","password":"local"})).status_code.should eq(403)
      endpoint.calls.should eq(0)
      client.get("/api/v1/capabilities").status_code.should eq(200)
      licensed = HTTP::Headers{"Cookie" => "joobqui.saas=#{remote.token}"}
      client.get("/api/v1/queues", headers: licensed).status_code.should eq(200)
      remote.active = false
      client.get("/api/v1/queues", headers: licensed).status_code.should eq(401)
      remote.active = true
      remote.failed = true
      client.get("/api/v1/queues", headers: licensed).status_code.should eq(503)
      remote.failed = false
      remote.role = "viewer"
      context = HTTP::Server::Context.new(HTTP::Request.new("GET", "/", licensed), HTTP::Server::Response.new(IO::Memory.new))
      principal = auth.authenticate(context).not_nil!
      principal.role.should eq(JoobQUI::Api::Role::Viewer)
      principal.account_id.should be_nil # never treat a SaaS numeric id as a local account
      protected_router = ApiSpec::SpecRouter.new
      writes = 0
      protected_router.post("/licensed-admin", role: JoobQUI::Api::Role::Admin) { |_| writes += 1; JoobQUI::Api::Response.no_content }
      protected_client = Azu::Testing::Client.new(app, [LS::L::LicensedGate.new(settings, remote, auth), protected_router.handler(auth)] of HTTP::Handler)
      begin
        protected_client.post("/api/v1/licensed-admin", headers: HTTP::Headers{"Cookie" => "joobqui.saas=#{remote.token}", "X-Requested-With" => "joobqui"}).status_code.should eq(403)
        writes.should eq(0)
        protected_client.post("/api/v1/licensed-admin", headers: HTTP::Headers{"Cookie" => "joobqui.saas=#{remote.token}", "Authorization" => "Basic ignored"}).status_code.should eq(401)
      ensure
        protected_client.close
      end
      remote.active = false
      principal.alive?.should be_false
    ensure
      client.close
    end
  end

  it "offers Sign in with JoobQ beside local accounts on a connected server" do
    remote = LS::Remote.new
    rsa = OpenSSL::PKey::RSA.new(2048)
    claims = LS::L::EntitlementClaims.new(iss: "https://issuer.example", org: remote.organization_id.to_s, cid: remote.deployment_id.to_s,
      origin: "https://queues.example", tier: "team", max_users: 5, max_deployments: 1, sso_allowed: false,
      iat: Time.utc.to_unix, exp: (Time.utc + 30.days).to_unix)
    keys = {"test" => rsa.public_key.to_pem}
    settings = LS::L::Settings.from_store(JoobQUI::Bootstrap::Document.new({} of String => String, license: LS::L::SmartToken.mint(claims, "a" * 64, rsa.to_pem)), public_keys: keys)
    verifier = LS::L::DeploymentVerifier.new(settings, public_keys: keys)
    app = Azu::App.new
    seen = [] of String?
    probe = LS::Endpoint.new
    app.router.get("/api/v1/queues", probe)
    app.router.post("/api/v1/session", probe)
    recorder = ->(context : HTTP::Server::Context) { seen << context.principal?.try(&.as?(JoobQUI::Api::Principal)).try(&.name); nil }
    spy = SpyHandler.new(recorder)
    client = Azu::Testing::Client.new(app, [LS::L::LicensedGate.new(settings, verifier, remote), spy] of HTTP::Handler)
    begin
      JSON.parse(client.get("/api/v1/license").body)["joobq_sign_in"].as_bool.should be_true
      start = client.get("/api/v1/saas/start")
      start.status_code.should eq(303)
      start.headers["Location"].should start_with("https://issuer.example/ui/authorize?")
      # Local sign-in still reaches the server's own accounts.
      client.post("/api/v1/session", headers: HTTP::Headers{"Content-Type" => "application/json"}, body: "{}").status_code.should eq(200)
      # A JoobQ sign-in cookie makes its member the caller.
      client.get("/api/v1/queues", headers: HTTP::Headers{"Cookie" => "joobqui.saas=#{remote.token}"}).status_code.should eq(200)
      seen.last.not_nil!.should start_with("saas:")
      client.get("/api/v1/queues").status_code.should eq(200)
      seen.last.should be_nil
      # A local API token is never sent to the portal, even beside a JoobQ cookie.
      client.get("/api/v1/queues", headers: HTTP::Headers{"Cookie" => "joobqui.saas=#{remote.token}", "Authorization" => "Bearer local-token"}).status_code.should eq(200)
      seen.last.should be_nil
      # A stale JoobQ cookie, or a portal that cannot be reached, leaves the local session in charge.
      remote.active = false
      client.get("/api/v1/queues", headers: HTTP::Headers{"Cookie" => "joobqui.saas=#{remote.token}"}).status_code.should eq(200)
      seen.last.should be_nil
      remote.active = true
      remote.failed = true
      client.get("/api/v1/queues", headers: HTTP::Headers{"Cookie" => "joobqui.saas=#{remote.token}"}).status_code.should eq(200)
      seen.last.should be_nil
      remote.failed = false
      # Signed in both ways: signing out drops the JoobQ cookie and still ends the local session (the server's route runs).
      app.router.delete("/api/v1/session", probe)
      before = probe.calls
      both = client.delete("/api/v1/session", headers: HTTP::Headers{"X-Requested-With" => "joobqui", "Cookie" => "joobqui.saas=#{remote.token}; joobqui.session=local"})
      both.status_code.should eq(200)
      probe.calls.should eq(before + 1)
      both.headers.get("Set-Cookie").join.downcase.should contain("joobqui.saas=")
    ensure
      client.close
    end
    # Without a verified licence (a development build) there is no JoobQ sign-in.
    unverified = LS::L::Settings.new("https://issuer.example", "https://queues.example", remote.organization_id, remote.deployment_id, "b" * 64)
    LS::L::LicensedGate.joobq_identity(unverified).should be_nil
  end

  it "binds the callback to the browser and clears the local session on sign-out even during a provider outage" do
    remote = LS::Remote.new
    settings = LS::L::Settings.new("https://issuer.example", "https://queues.example", remote.organization_id, remote.deployment_id, "b" * 64)
    auth = LS::L::LicensedAuthenticator.new(remote)
    app = Azu::App.new
    client = Azu::Testing::Client.new(app, [LS::L::LicensedGate.new(settings, remote, auth)] of HTTP::Handler)
    begin
      start = client.get("/api/v1/saas/start")
      start.status_code.should eq(303)
      start.headers["Location"].should start_with("https://issuer.example/ui/authorize?")
      params = URI.parse(start.headers["Location"]).query_params
      path = "/api/v1/saas/callback?#{URI::Params{"code" => "c" * 64, "state" => params["state"]}}"
      refused = client.get(path, headers: HTTP::Headers{"Cookie" => ""})
      refused.status_code.should eq(303)
      refused.headers["Location"].should eq("/ui/login?saas_error=invalid_login_state")
      cookie = HTTP::Cookies.from_server_headers(start.headers)[LS::L::LicensedGate::STATE_COOKIE].value
      callback = client.get(path, headers: HTTP::Headers{"Cookie" => "#{LS::L::LicensedGate::STATE_COOKIE}=#{cookie}"})
      callback.status_code.should eq(303)
      callback.headers["Location"].should eq("/ui/")
      callback.headers.get("Set-Cookie").join.should contain("HttpOnly")
      callback.headers.get("Set-Cookie").join.should contain("Secure")
      client.delete("/api/v1/session").status_code.should eq(403)
      result = client.delete("/api/v1/session", headers: HTTP::Headers{"X-Requested-With" => "joobqui", "Cookie" => "joobqui.saas=#{remote.token}"})
      result.status_code.should eq(204)
      remote.revocations.should eq(1)
      result.headers.get("Set-Cookie").join.downcase.should contain("max-age=0")
    ensure
      client.close
    end
  end

  it "rejects an identity for the wrong deployment and never caches it" do
    remote = LS::Remote.new
    settings = LS::L::Settings.new("https://issuer.example", "https://queues.example", remote.organization_id, remote.deployment_id, "b" * 64)
    wrong = LS::L::Identity.new("42", remote.organization_id, UUID.random, "Shared user", "admin", (Time.utc + 1.hour).to_unix)
    http = LS::HTTP.new(wrong)
    reader = LS::L::SaaSIdentity.new(settings, http, public_keys: LS.public_keys)
    2.times { expect_raises(LS::L::Failure, "invalid_license_response") { reader.identity(remote.token) } }
    http.calls.should eq(2)
    valid = LS::L::Identity.new("42", remote.organization_id, remote.deployment_id, "Shared user", "viewer", (Time.utc + 1.hour).to_unix)
    http.identity = valid
    jwt = LS.issue_jwt(valid)
    # An assertion signed by a key outside the baked ring is refused, even though the issuer "published" it.
    stranger = {"default" => OpenSSL::PKey::RSA.new(2048).public_key.to_pem}
    expect_raises(LS::L::Failure) { LS::L::SaaSIdentity.new(settings, http, public_keys: stranger).identity(jwt) }
    tick = Time.instant
    reader = LS::L::SaaSIdentity.new(settings, http, -> { tick }, public_keys: LS.public_keys)
    reader.identity(jwt).not_nil!.role.should eq("viewer")
    calls = http.calls
    http.failed = true
    reader.identity(jwt).should_not be_nil
    http.calls.should eq(calls)
    tick += 6.seconds
    expect_raises(LS::L::Failure, "license_service_unavailable") { reader.identity(jwt) }
  end

  it "names its version on authenticated SDK calls only, and warns once about an older SDK" do
    client = LS.sdk_client
    JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => "t" * 40} of String => String?)
    begin
      old = HTTP::Headers{"Authorization" => "Bearer #{"t" * 40}", "X-JoobQ-SDK" => "python/0.0.1"}
      Log.capture("joobqui.api") do |logs|
        2.times { client.get("/api/v1/sdk/probe", headers: old).headers["X-JoobQ-Server"]?.should eq(JoobQUI::VERSION) }
        logs.@entries.count(&.message.includes?("SDK python 0.0.1")).should eq(1)
      end
      denied = client.get("/api/v1/sdk/probe", headers: HTTP::Headers{"Authorization" => "Bearer wrong"})
      denied.status_code.should eq(401)
      denied.headers["X-JoobQ-Server"]?.should be_nil
      error = JSON.parse(denied.body)["error"]
      {error["code"].as_s, error["jq_code"].as_s, error["docs_url"].as_s}.should eq(
        {"sdk_token_required", JoobQUI::Api::ErrorCodes.jq("sdk_token_required"), "https://joobq.io/errors/#{JoobQUI::Api::ErrorCodes.jq("sdk_token_required")}"})
    ensure
      client.close
      JoobQUI::Settings::Live.reset
    end
  end

  it "refuses an SDK below JOOBQUI_SDK_MIN_VERSION with 426 before the gateway, and only when the minimum is set and valid" do
    endpoint = LS::Endpoint.new
    client = LS.sdk_client(endpoint)
    token = "Bearer #{"t" * 40}"
    sdk = ->(version : String?) { version ? HTTP::Headers{"Authorization" => token, "X-JoobQ-SDK" => version} : HTTP::Headers{"Authorization" => token} }
    begin
      JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => "t" * 40, "JOOBQUI_SDK_MIN_VERSION" => " 0.7.1 "} of String => String?)
      old = client.get("/api/v1/sdk/probe", headers: sdk.call("python/0.7.0"))
      old.status_code.should eq(426)
      old.headers["X-JoobQ-Server"]?.should eq(JoobQUI::VERSION)
      jq = JoobQUI::Api::ErrorCodes.jq("sdk_too_old").not_nil!
      JSON.parse(old.body).should eq(JSON.parse({error: {code: "sdk_too_old", jq_code: jq, docs_url: JoobQUI::Api::ErrorCodes.docs_url(jq),
                                                         message: "joobq python 0.7.0 is older than the oldest this server supports (0.7.1); upgrade to #{JoobQUI::VERSION} or later",
                                                         details: {min: "0.7.1", server: JoobQUI::VERSION, sdk: "0.7.0"}}}.to_json))
      endpoint.calls.should eq(0)
      ["python/0.7.1", "go/0.10.0", nil, "python/0.7", "garbled"].each do |header|
        client.get("/api/v1/sdk/probe", headers: sdk.call(header)).status_code.should eq(200)
      end
      endpoint.calls.should eq(5)
      client.get("/api/v1/sdk/probe", headers: HTTP::Headers{"X-JoobQ-SDK" => "python/0.0.1"}).status_code.should eq(401)

      JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => "t" * 40, "JOOBQUI_SDK_MIN_VERSION" => nil} of String => String?)
      client.get("/api/v1/sdk/probe", headers: sdk.call("python/0.0.1")).status_code.should eq(200)
      Log.capture("joobqui.api") do |logs|
        JoobQUI::Settings::Live.replace({"JOOBQUI_SDK_TOKEN" => "t" * 40, "JOOBQUI_SDK_MIN_VERSION" => "v9.0"} of String => String?)
        2.times { client.get("/api/v1/sdk/probe", headers: sdk.call("python/0.0.1")).status_code.should eq(200) }
        logs.@entries.count(&.message.includes?("JOOBQUI_SDK_MIN_VERSION")).should eq(1)
      end
      endpoint.calls.should eq(8)
    ensure
      client.close
      JoobQUI::Settings::Live.reset
    end
  end
end

require "../src/cli/control_plane_cli"

module LicensedSelfhostSpec
  class Gateway < L::BillingGateway
    getter customer_id = "cus_#{UUID.random.to_s.delete('-')}"
    getter subscription_id = "sub_#{UUID.random.to_s.delete('-')}"
    property paid = true

    def customer(organization_id : UUID) : String
      customer_id
    end

    def checkout(customer_id : String, organization_id : UUID, key : String, plan : JoobQUI::Licensing::Plan) : String
      "https://checkout.stripe.com/test"
    end

    def portal(customer_id : String) : String
      "https://billing.stripe.com/test"
    end

    def subscription(id : String) : L::Subscription
      L::Subscription.new(customer_id, id, paid ? "active" : "past_due", Time.utc + 30.days, paid)
    end

    def customer_for_charge(id : String) : String
      customer_id
    end
  end

  class Limit < JoobQUI::ControlPlane::RateLimiter
    def allow?(bucket : String, limit : Int32, seconds : Int32 = 60) : Bool
      true
    end
  end

  # Test-only bridge exercises the actual issuer endpoints. Production always
  # uses the HTTPS client; no runtime fixture-mode switch is provided.
  class Bridge < L::LicenseHTTP
    property failed = false

    def initialize(@client : Azu::Testing::Client, @settings : L::Settings); end

    def get(path : String) : JSON::Any
      raise L::Failure.new(503, "license_service_unavailable") if failed
      result = @client.get(path)
      raise L::Failure.new(503, "license_service_unavailable") unless result.status_code == 200
      JSON.parse(result.body)
    end

    def post(path : String, params : URI::Params) : JSON::Any
      raise L::Failure.new(503, "license_service_unavailable") if failed
      headers = ::HTTP::Headers{"Authorization" => "Basic #{Base64.strict_encode("#{@settings.client_id}:#{@settings.secret}")}", "Content-Type" => "application/x-www-form-urlencoded"}
      result = @client.post(path, headers: headers, body: params.to_s)
      raise L::Failure.new(503, "license_service_unavailable") unless result.status_code == 200
      JSON.parse(result.body)
    end
  end
end

alias LicensedControlPlane = JoobQUI::ControlPlane

if database_url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "SaaS issuer to licensed self-hosted application integration" do
    it "completes shared login, denies access after failed payment, and recovers without a local authentication fallback" do
      db = DB.open(database_url)
      LicensedControlPlane::Migrations.run(db)
      box = LicensedControlPlane::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
      control = LicensedControlPlane::PostgresControlState.new(db, box)
      organization = control.organizations.create("sso-#{UUID.random}", "Shared login")
      account = db.query_one("INSERT INTO accounts(email,username,password_hash,active) VALUES ($1,'sso-user','unused',true) RETURNING id", "#{UUID.random}@example.test", as: Int64)
      control.organizations.grant(organization.id, account, JoobQPro::Tenancy::Role::Operator)
      LS.settings("https://issuer.example")
      principal = LicensedControlPlane::Principal.new(organization.id, account, JoobQPro::Tenancy::Role::Operator, organization_locked: false)
      browser = LicensedControlPlane::PostgresBrowserSessions.new(db).issue(principal, LicensedControlPlane::PostgresSessions.new(db).issue(account))
      ledger = LS::L::Ledger.new(db)
      gateway = LS::Gateway.new
      ledger.attach_customer(organization.id, gateway.customer_id)
      ledger.update(gateway.subscription(gateway.subscription_id))
      actor = LS::L::Actor.new(organization.id, account, "admin")
      deployment, secret, _smart_token = ledger.register(actor, "https://queues.example")
      billing = LS::L::Billing.new(ledger, gateway)
      settings = LS::L::Settings.new("https://issuer.example", deployment.origin, organization.id, deployment.id, secret)
      central_app = Azu::App.new
      central_app.router.mount_authly
      central_app.router.post "/v1/licensing/authorizations", LicensedControlPlane::LicensingHTTP.new(ledger, billing, LS::Limit.new, "authorize")
      central = Azu::Testing::Client.new(central_app, [LicensedControlPlane::ApiBoundary.new, LicensedControlPlane::AuthHandler.new(LicensedControlPlane::PostgresAuthenticator.new(db)), LicensedControlPlane::RequestBodyLimiter.new] of HTTP::Handler)
      bridge = LS::Bridge.new(central, settings)
      tick = Time.instant
      reader = LS::L::SaaSIdentity.new(settings, bridge, -> { tick }, public_keys: LS.public_keys)
      auth = LS::L::LicensedAuthenticator.new(reader)
      app = Azu::App.new
      endpoint = LS::Endpoint.new
      app.router.get "/api/v1/queues", endpoint
      client = Azu::Testing::Client.new(app, [LS::L::LicensedGate.new(settings, reader, auth)] of HTTP::Handler)
      begin
        client.get("/api/v1/queues").status_code.should eq(401)
        started = client.get("/api/v1/saas/start")
        params = URI.parse(started.headers["Location"]).query_params
        headers = HTTP::Headers{"Cookie" => "joobqui.control_session=#{browser}", "X-Organization-ID" => organization.id.to_s, "X-Requested-With" => "joobqui", "Content-Type" => "application/json"}
        authorization = central.post("/v1/licensing/authorizations", headers: headers, body: {client_id: deployment.id.to_s, challenge: params["challenge"], state: params["state"], redirect_uri: deployment.callback}.to_json)
        authorization.status_code.should eq(200)
        callback = URI.parse(JSON.parse(authorization.body)["redirect_uri"].as_s)
        completed = client.get(callback.request_target)
        completed.status_code.should eq(303)
        client.get("/api/v1/queues").status_code.should eq(200)
        gateway.paid = false
        ledger.update(gateway.subscription(gateway.subscription_id))
        tick += 6.seconds
        denied = client.get("/api/v1/queues")
        denied.status_code.should eq(402)
        JSON.parse(denied.body)["error"]["code"].as_s.should eq("paid_license_required")
        bridge.failed = true
        client.get("/api/v1/queues").status_code.should eq(503)
        gateway.paid = true
        ledger.update(gateway.subscription(gateway.subscription_id))
        bridge.failed = false
        client.get("/api/v1/queues").status_code.should eq(200)
        client.delete("/api/v1/session", headers: HTTP::Headers{"X-Requested-With" => "joobqui"}).status_code.should eq(204)
        client.get("/api/v1/queues").status_code.should eq(401)
        # Signing out locally does not sign the person out of SaaS itself.
        LicensedControlPlane::PostgresAuthenticator.new(db).authenticate(browser, organization.id.to_s).should_not be_nil
      ensure
        client.close
        central.close
        db.close
      end
    end
  end
end

describe "Self-hosted SmartToken DeploymentVerifier, Local Identity & Seat Limits" do
  it "verifies the saved licence against the baked keys, unblocks local identity, gates SSO by tier, and enforces seat limits" do
    rsa = OpenSSL::PKey::RSA.new(2048)
    secret = "a" * 64
    org_id = UUID.random
    dep_id = UUID.random
    claims = JoobQUI::Licensing::EntitlementClaims.new(
      iss: "https://issuer.example",
      org: org_id.to_s,
      cid: dep_id.to_s,
      origin: "https://queues.example",
      tier: "starter",
      max_users: 5,
      max_deployments: 1,
      sso_allowed: false,
      iat: Time.utc.to_unix,
      exp: (Time.utc + 30.days).to_unix
    )
    raw_token = JoobQUI::Licensing::SmartToken.mint(claims, secret, rsa.to_pem)
    baked_keys = {"test" => rsa.public_key.to_pem}

    settings = JoobQUI::Licensing::Settings.from_store(JoobQUI::Bootstrap::Document.new({} of String => String, license: raw_token), public_keys: baked_keys)
    settings.organization_id.should eq(org_id)
    settings.client_id.should eq(dep_id)
    settings.source.should eq("joobq")

    verifier = JoobQUI::Licensing::DeploymentVerifier.new(settings, public_keys: baked_keys)
    verifier.eligible?.should be_true
    verifier.tier.should eq("starter")
    verifier.max_users.should eq(5)
    verifier.sso_allowed?.should be_false

    app = Azu::App.new
    endpoint = LS::Endpoint.new
    %w[/api/v1/queues /api/v1/session /api/v1/accounts /api/v1/users /api/v1/auth/oidc/start /api/v1/worker-join/config /api/v1/worker-join-tokens].each do |path|
      app.router.get(path, endpoint)
      app.router.post(path, endpoint)
    end
    client = Azu::Testing::Client.new(app, [JoobQUI::Licensing::LicensedGate.new(settings, verifier)] of HTTP::Handler)
    begin
      # Local identity routes are unblocked in self-hosted mode
      client.post("/api/v1/session", headers: HTTP::Headers{"Content-Type" => "application/json"}, body: "{}").status_code.should eq(200)
      client.post("/api/v1/accounts", headers: HTTP::Headers{"Content-Type" => "application/json"}, body: "{}").status_code.should eq(200)
      client.get("/api/v1/queues").status_code.should eq(200)

      # The licence endpoint is public: it says how sign-in works and nothing about the entitlements (tier, seats, live
      # user count, expiry), which would also cost a database count per anonymous call.
      lic_resp = client.get("/api/v1/license")
      lic_resp.status_code.should eq(200)
      lic_body = JSON.parse(lic_resp.body)
      lic_body["shared_login"].as_bool.should be_false
      lic_body.as_h.keys.sort.should eq(%w[configured issuer joobq_sign_in shared_login trial])

      # Starter tier blocks OIDC SSO with 402 sso_upgrade_required
      sso_resp = client.get("/api/v1/auth/oidc/start")
      sso_resp.status_code.should eq(402)
      JSON.parse(sso_resp.body)["error"]["code"].as_s.should eq("sso_upgrade_required")

      # Expired token triggers 402 paid_license_required on operational routes while keeping /api/v1/session open
      expired_claims = JoobQUI::Licensing::EntitlementClaims.new(
        iss: "https://issuer.example",
        org: org_id.to_s,
        cid: dep_id.to_s,
        origin: "https://queues.example",
        tier: "starter",
        max_users: 5,
        max_deployments: 1,
        sso_allowed: false,
        iat: (Time.utc - 60.days).to_unix,
        exp: (Time.utc - 1.day).to_unix
      )
      expired_raw = JoobQUI::Licensing::SmartToken.mint(expired_claims, secret, rsa.to_pem)
      verifier.apply_token!(JoobQUI::Licensing::SmartToken.parse(expired_raw, baked_keys), "env")
      verifier.eligible?.should be_false

      q_resp = client.get("/api/v1/queues")
      q_resp.status_code.should eq(402)
      JSON.parse(q_resp.body)["error"]["code"].as_s.should eq("paid_license_required")
      # The gate's envelope names the JQ code too (it is not the API's Azu envelope, so it writes them itself).
      JSON.parse(q_resp.body)["error"]["jq_code"].as_s.should eq(JoobQUI::Api::ErrorCodes.jq("paid_license_required"))
      JSON.parse(q_resp.body)["error"]["docs_url"].as_s.should eq("https://joobq.io/errors/#{JoobQUI::Api::ErrorCodes.jq("paid_license_required")}")
      client.post("/api/v1/session", headers: HTTP::Headers{"Content-Type" => "application/json"}, body: "{}").status_code.should eq(200)
      # Workers that joined by token keep running Core (Pro stays off through the key binding), and an admin can still
      # see and revoke their tokens.
      client.get("/api/v1/worker-join/config").status_code.should eq(200)
      client.get("/api/v1/worker-join-tokens").status_code.should eq(200)
    ensure
      client.close
    end

    # Seat limit enforcement check
    JoobQUI::AccountService.check_seat_available!(active_count: 4, max_users: 5)
    expect_raises(JoobQUI::AccountService::Error, /license_user_limit_reached/) do
      JoobQUI::AccountService.check_seat_available!(active_count: 5, max_users: 5)
    end
    JoobQUI::AccountService.check_seat_available!(active_count: 500, max_users: 0)
  end
end

class SpyHandler
  include HTTP::Handler

  def initialize(@record : Proc(HTTP::Server::Context, Nil))
  end

  def call(context : HTTP::Server::Context) : Nil
    @record.call(context)
    call_next(context)
  end
end
