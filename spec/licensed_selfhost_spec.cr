require "spec"
require "../src/services/api"
require "../src/handlers/licensed_gate"
require "azu/testing"
require "./support/license_proof"

module LicensedSelfhostSpec
  alias L = JoobQUI::Licensing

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
    property forged_proof = false
    property identity : L::Identity
    getter calls = 0

    def initialize(@identity); end

    def post(path : String, params : URI::Params) : JSON::Any
      @calls += 1
      raise L::Failure.new(503, "license_service_unavailable") if failed
      proof = LicenseProofFixture.signer.sign(identity, params["token"].to_s, params["nonce"].to_s)
      proof = "forged.claims.signature" if forged_proof
      JSON.parse({active: active, identity: identity, proof: proof}.to_json)
    end
  end
end

alias LS = LicensedSelfhostSpec

describe "Mandatory shared login and license enforcement" do
  it "rejects missing or unsafe production settings and redacts the instance secret" do
    expect_raises(LS::L::Failure) { LS::L::Settings.from_env({} of String => String) }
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

  it "pins the vendor key and binds paid assertions to nonce, token, issuer and identity" do
    remote = LS::Remote.new
    identity = remote.identity(remote.token).not_nil!
    signer = LicenseProofFixture.signer
    verifier = LicenseProofFixture.verifier
    nonce = Random::Secure.urlsafe_base64(32)
    proof = signer.sign(identity, remote.token, nonce)
    verifier.verify(proof, remote.token, nonce, "https://issuer.example").role.should eq("operator")
    expect_raises(LS::L::Failure) { verifier.verify(proof, "different-token", nonce, "https://issuer.example") }
    expect_raises(LS::L::Failure) { verifier.verify(proof, remote.token, "different-nonce", "https://issuer.example") }
    expect_raises(LS::L::Failure) { verifier.verify(proof, remote.token, nonce, "https://fake-licensing.example") }
    test_mode = LS::L::ProofSigner.new("test-only", LicenseProofFixture::PRIVATE, "https://issuer.example", false)
    expect_raises(LS::L::Failure) { verifier.verify(test_mode.sign(identity, remote.token, nonce), remote.token, nonce, "https://issuer.example") }
    parts = proof.split('.')
    header = Base64.urlsafe_encode({alg: "none", typ: "joobqui-license-v1", kid: "test-only"}.to_json, padding: false)
    expect_raises(LS::L::Failure) { verifier.verify("#{header}.#{parts[1]}.#{parts[2]}", remote.token, nonce, "https://issuer.example") }
    claims = JSON.parse(Base64.decode_string(parts[1].tr("-_", "+/") + "=" * ((4 - parts[1].size % 4) % 4)))
    claims["identity"].as_h["role"] = JSON::Any.new("admin")
    changed = Base64.urlsafe_encode(claims.to_json, padding: false)
    expect_raises(LS::L::Failure) { verifier.verify("#{parts[0]}.#{changed}.#{parts[2]}", remote.token, nonce, "https://issuer.example") }
    expect_raises(LS::L::Failure) { LS::L::ProofVerifier.new("{}") }
    expect_raises(LS::L::Failure) { LS::L::ProofVerifier.new({"not-public" => LicenseProofFixture::PRIVATE}.to_json) }
    LS::L.origin("HTTPS://Queues.Example:443/").should eq("https://queues.example")
    if LS::L::ProofVerifier::EMBEDDED_KEYS.empty?
      previous = ENV["JOOBQUI_LICENSE_PUBLIC_KEYS_BASE64"]?
      begin
        ENV["JOOBQUI_LICENSE_PUBLIC_KEYS_BASE64"] = Base64.strict_encode(LicenseProofFixture::PUBLIC)
        expect_raises(LS::L::Failure, "missing_embedded_license_trust") { LS::L::ProofVerifier.production }
      ensure
        if previous
          ENV["JOOBQUI_LICENSE_PUBLIC_KEYS_BASE64"] = previous
        else
          ENV.delete("JOOBQUI_LICENSE_PUBLIC_KEYS_BASE64")
        end
      end
    end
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

  it "answers the licence route itself, for any ordinary verb and without a session" do
    remote = LS::Remote.new
    settings = LS::L::Settings.new("https://issuer.example", "https://queues.example", remote.organization_id, remote.deployment_id, "b" * 64)
    auth = LS::L::LicensedAuthenticator.new(remote)
    client = Azu::Testing::Client.new(Azu::App.new, [LS::L::LicensedGate.new(settings, remote, auth)] of HTTP::Handler)
    begin
      %w[get post put patch delete].each do |verb|
        response = client.request(verb.upcase, "/api/v1/license")
        response.status_code.should eq(200)
        response.headers["Cache-Control"].should eq("no-store")
        response.headers["Referrer-Policy"].should eq("no-referrer")
        JSON.parse(response.body).as_h.keys.sort!.should eq(%w[configured issuer shared_login])
      end
    ensure
      client.close
    end
  end

  it "rejects an identity for the wrong deployment and never caches it" do
    remote = LS::Remote.new
    settings = LS::L::Settings.new("https://issuer.example", "https://queues.example", remote.organization_id, remote.deployment_id, "b" * 64)
    wrong = LS::L::Identity.new("42", remote.organization_id, UUID.random, "Shared user", "admin", (Time.utc + 1.hour).to_unix)
    http = LS::HTTP.new(wrong)
    reader = LS::L::SaaSIdentity.new(settings, http, verifier: LicenseProofFixture.verifier)
    2.times { expect_raises(LS::L::Failure, "invalid_license_response") { reader.identity(remote.token) } }
    http.calls.should eq(2)
    valid = LS::L::Identity.new("42", remote.organization_id, remote.deployment_id, "Shared user", "viewer", (Time.utc + 1.hour).to_unix)
    http.identity = valid
    http.forged_proof = true
    expect_raises(LS::L::Failure) { reader.identity(remote.token) }
    http.forged_proof = false
    tick = Time.instant
    reader = LS::L::SaaSIdentity.new(settings, http, -> { tick }, verifier: LicenseProofFixture.verifier)
    reader.identity(remote.token).not_nil!.role.should eq("viewer")
    calls = http.calls
    http.failed = true
    reader.identity(remote.token).should_not be_nil
    http.calls.should eq(calls)
    tick += 6.seconds
    expect_raises(LS::L::Failure, "license_service_unavailable") { reader.identity(remote.token) }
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

    def checkout(customer_id : String, organization_id : UUID, key : String) : String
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
      principal = LicensedControlPlane::Principal.new(organization.id, account, JoobQPro::Tenancy::Role::Operator, organization_locked: false)
      browser = LicensedControlPlane::PostgresBrowserSessions.new(db).issue(principal, LicensedControlPlane::PostgresSessions.new(db).issue(account))
      ledger = LS::L::Ledger.new(db)
      gateway = LS::Gateway.new
      ledger.attach_customer(organization.id, gateway.customer_id)
      ledger.update(gateway.subscription(gateway.subscription_id))
      actor = LS::L::Actor.new(organization.id, account, "admin")
      deployment, secret = ledger.register(actor, "https://queues.example")
      billing = LS::L::Billing.new(ledger, gateway)
      settings = LS::L::Settings.new("https://issuer.example", deployment.origin, organization.id, deployment.id, secret)
      central_app = Azu::App.new
      %w[token introspect revoke].each { |action| central_app.router.post "/oauth/#{action}", LicensedControlPlane::LicensingHTTP.new(ledger, billing, LS::Limit.new, action, signer: LicenseProofFixture.signer) }
      central_app.router.post "/v1/licensing/authorizations", LicensedControlPlane::LicensingHTTP.new(ledger, billing, LS::Limit.new, "authorize", signer: LicenseProofFixture.signer)
      central = Azu::Testing::Client.new(central_app, [LicensedControlPlane::ApiBoundary.new, LicensedControlPlane::AuthHandler.new(LicensedControlPlane::PostgresAuthenticator.new(db)), LicensedControlPlane::RequestBodyLimiter.new] of HTTP::Handler)
      bridge = LS::Bridge.new(central, settings)
      tick = Time.instant
      reader = LS::L::SaaSIdentity.new(settings, bridge, -> { tick }, verifier: LicenseProofFixture.verifier)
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
