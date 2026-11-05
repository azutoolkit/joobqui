require "spec"
require "../../src/cli/control_plane_cli"
require "azu/testing"

module PaidLicenseSpec
  alias L = JoobQUI::Licensing
  alias CP = JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

  class FakeLimiter < CP::RateLimiter
    property enabled = true

    def allow?(bucket : String, limit : Int32, seconds : Int32 = 60) : Bool
      enabled
    end
  end

  class HTTP < L::BillingHTTP
    property value : JSON::Any
    getter calls = [] of {String, String, String?}

    def initialize(@value); end

    def call(method : String, path : String, params : URI::Params, key : String? = nil) : JSON::Any
      calls << {method, path, key}
      value
    end
  end

  class Gateway < L::BillingGateway
    property eligible = true
    property customer_id = "cus_license_test"
    property subscription_id = "sub_license_test"
    getter reads = 0

    def customer(organization_id : UUID) : String
      customer_id
    end

    def checkout(customer_id : String, organization_id : UUID, key : String, tier : String = "starter") : String
      "https://checkout.stripe.com/c/pay/test"
    end

    def portal(customer_id : String) : String
      "https://billing.stripe.com/p/session/test"
    end

    def subscription(id : String) : L::Subscription
      @reads += 1
      L::Subscription.new(customer_id, id, eligible ? "active" : "past_due", Time.utc + 30.days, eligible, "starter")
    end

    def customer_for_charge(id : String) : String
      customer_id
    end
  end

  def self.subscription
    JSON.parse({id: "sub_paid", customer: "cus_paid", status: "active", livemode: false, current_period_end: (Time.utc + 30.days).to_unix, items: {data: [{price: {id: "price_selfhost"}, quantity: 1}]}, latest_invoice: {paid: true, status: "paid", amount_paid: 2000, charge: {paid: true, refunded: false, disputed: false}, lines: {data: [{period: {end: (Time.utc + 30.days).to_unix}}]}}}.to_json)
  end
end

alias PL = PaidLicenseSpec

describe "Smart Token specification and offline verification" do
  it "mints and parses a valid smart token with RS256 claims and secret" do
    rsa = OpenSSL::PKey::RSA.new(2048)
    key_pem = rsa.to_pem
    public_pem = rsa.public_key.to_pem

    deployment_id = UUID.random
    secret = Random::Secure.hex(32)
    claims = JoobQUI::Licensing::EntitlementClaims.new(
      iss: "https://control.example.com",
      org: UUID.random.to_s,
      cid: deployment_id.to_s,
      origin: "https://queues.example",
      tier: "team",
      max_users: 25,
      max_deployments: 5,
      sso_allowed: true,
      iat: Time.utc.to_unix,
      exp: (Time.utc + 30.days).to_unix
    )

    smart_token = JoobQUI::Licensing::SmartToken.mint(claims, secret, key_pem)
    smart_token.should start_with("jq_lic_")
    smart_token.should contain(".")

    # Offline verification with public key
    token = JoobQUI::Licensing::SmartToken.parse(smart_token, public_pem)
    token.expired?.should be_false
    token.claims.deployment_id.should eq(deployment_id)
    token.claims.tier_enum.should eq(JoobQUI::Licensing::Tier::Team)
    token.claims.max_users.should eq(25)
    token.claims.max_deployments.should eq(5)
    token.claims.sso_allowed.should be_true

    # Secret verification check
    token.secret.should eq(secret)
    Crypto::Subtle.constant_time_compare(token.secret, secret).should be_true
    Crypto::Subtle.constant_time_compare(token.secret, "0" * 64).should be_false
  end

  it "verifies decoupled expiry check for expired tokens" do
    rsa = OpenSSL::PKey::RSA.new(2048)
    key_pem = rsa.to_pem
    public_pem = rsa.public_key.to_pem

    deployment_id = UUID.random
    secret = Random::Secure.hex(32)
    claims = JoobQUI::Licensing::EntitlementClaims.new(
      iss: "https://control.example.com",
      org: UUID.random.to_s,
      cid: deployment_id.to_s,
      origin: "https://queues.example",
      tier: "enterprise",
      max_users: 0,
      max_deployments: 100,
      sso_allowed: true,
      iat: (Time.utc - 30.days).to_unix,
      exp: (Time.utc - 1.day).to_unix
    )

    smart_token = JoobQUI::Licensing::SmartToken.mint(claims, secret, key_pem)
    token = JoobQUI::Licensing::SmartToken.parse(smart_token, public_pem)
    token.expired?.should be_true
  end

  it "rejects tampered tokens" do
    rsa = OpenSSL::PKey::RSA.new(2048)
    key_pem = rsa.to_pem
    public_pem = rsa.public_key.to_pem

    deployment_id = UUID.random
    secret = Random::Secure.hex(32)
    claims = JoobQUI::Licensing::EntitlementClaims.new(
      iss: "https://control.example.com",
      org: UUID.random.to_s,
      cid: deployment_id.to_s,
      origin: "https://queues.example",
      tier: "starter",
      max_users: 5,
      max_deployments: 1,
      sso_allowed: false,
      iat: Time.utc.to_unix,
      exp: (Time.utc + 30.days).to_unix
    )

    smart_token = JoobQUI::Licensing::SmartToken.mint(claims, secret, key_pem)
    tampered = smart_token + "tamper"
    expect_raises(JoobQUI::Licensing::Failure, "invalid_license_token") do
      JoobQUI::Licensing::SmartToken.parse(tampered, public_pem)
    end
  end
end

describe "Multi-tier Stripe pricing and checkout" do
  it "maps prices correctly across starter, team, and enterprise tiers" do
    http = PL::HTTP.new(PL.subscription)
    prices = {
      "starter"    => "price_starter123",
      "team"       => "price_team456",
      "enterprise" => "price_enterprise789",
    }
    gateway = PL::L::StripeGateway.new(http, prices, "https://console.example", false)
    gateway.price_for("starter").should eq("price_starter123")
    gateway.price_for("team").should eq("price_team456")
    gateway.price_for("enterprise").should eq("price_enterprise789")
    gateway.tier_for_price("price_starter123").should eq("starter")
    gateway.tier_for_price("price_team456").should eq("team")
    gateway.tier_for_price("price_enterprise789").should eq("enterprise")
    gateway.valid_price?("price_starter123").should be_true
    gateway.valid_price?("price_invalid").should be_false
  end
end

describe "Stripe paid evidence and webhook authenticity" do
  it "requires paid, undisputed, unrefunded card evidence for the configured price and period" do
    http = PL::HTTP.new(PL.subscription)
    gateway = PL::L::StripeGateway.new(http, "price_selfhost", "https://console.example", false)
    gateway.subscription("sub_paid").eligible.should be_true
    %w[trialing past_due canceled incomplete].each do |state|
      http.value = PL.subscription
      http.value.as_h["status"] = JSON::Any.new(state)
      gateway.subscription("sub_paid").eligible.should be_false
    end
    ["refunded", "disputed"].each do |flag|
      http.value = PL.subscription
      http.value["latest_invoice"]["charge"].as_h[flag] = JSON::Any.new(true)
      gateway.subscription("sub_paid").eligible.should be_false
    end
    http.value = PL.subscription
    http.value["latest_invoice"].as_h["amount_paid"] = JSON::Any.new(0_i64)
    gateway.subscription("sub_paid").eligible.should be_false
    http.value = PL.subscription
    http.value["items"]["data"][0]["price"].as_h["id"] = JSON::Any.new("price_other")
    gateway.subscription("sub_paid").eligible.should be_false
    http.value = PL.subscription
    http.value["latest_invoice"]["lines"]["data"][0]["period"].as_h["end"] = JSON::Any.new(1_i64)
    gateway.subscription("sub_paid").eligible.should be_false
    http.value = PL.subscription
    live = PL::L::StripeGateway.new(http, "price_selfhost", "https://console.example", true)
    live.subscription("sub_paid").eligible.should be_false
  end

  it "checks Stripe signatures, timestamp bounds and rotated signature entries" do
    secret = "whsec_" + "x" * 32
    now = Time.utc
    verifier = PL::L::StripeSignature.new(secret, -> { now })
    body = %({"id":"evt_test","type":"invoice.paid","data":{"object":{}}})
    signature = OpenSSL::HMAC.hexdigest(:sha256, secret, "#{now.to_unix}.#{body}")
    verifier.verify(body, "t=#{now.to_unix},v1=#{"0" * 64},v1=#{signature}")["id"].as_s.should eq("evt_test")
    expect_raises(PL::L::Failure) { verifier.verify(body + " ", "t=#{now.to_unix},v1=#{signature}") }
    expect_raises(PL::L::Failure) { verifier.verify(body, "t=#{now.to_unix - 301},v1=#{signature}") }
    expect_raises(PL::L::Failure) { verifier.verify(body, "t=#{now.to_unix},t=#{now.to_unix},v1=#{signature}") }
  end
end

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  ENV["JOOBQUI_ENCRYPTION_KEYS"] = "test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}"
  ENV["DATABASE_URL"] = url
  ENV["JOOBQUI_METRICS_TOKEN"] = "m" * 32
  describe "Paid deployments and SaaS authorization against PostgreSQL" do
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=12")
    PL::CP::Migrations.run(db)
    box = PL::CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
    state = PL::CP::PostgresControlState.new(db, box)
    org = state.organizations.create("license-#{UUID.random}", "Licensed organization")
    other = state.organizations.create("license-other-#{UUID.random}", "Other organization")
    password = "shared-SaaS-password-0123456789"
    account = db.query_one("INSERT INTO accounts(email,username,password_hash,active) VALUES ($1,'license-user',$2,true) RETURNING id", "#{UUID.random}@example.test", Crypto::Bcrypt::Password.create(password).to_s, as: Int64)
    state.organizations.grant(org.id, account, PL::T::Role::Admin)
    principal = PL::CP::Principal.new(org.id, account, PL::T::Role::Admin, organization_locked: false)
    actor = PL::L::Actor.new(org.id, account, "admin")
    viewer = actor.copy_with(role: "viewer")
    ledger = PL::L::Ledger.new(db)
    gateway = PL::Gateway.new
    gateway.customer_id = "cus_#{UUID.random.to_s.delete('-')}"
    gateway.subscription_id = "sub_#{UUID.random.to_s.delete('-')}"
    billing = PL::L::Billing.new(ledger, gateway)
    browser = PL::CP::PostgresBrowserSessions.new(db).issue(principal, PL::CP::PostgresSessions.new(db).issue(account))
    limiter = PL::FakeLimiter.new
    directory = PL::CP::ConsoleDirectory.new(PL::CP::PostgresOrganizationsReader.new(db))
    Spec.after_suite { db.close }

    it "denies unpaid organizations and viewers, and binds client credentials to one organization" do
      expect_raises(PL::L::Failure, "paid_license_required") { ledger.register(actor, "https://queues.example") }
      expect_raises(PL::L::Failure, "admin_required") { ledger.register(viewer, "https://queues.example") }
      ledger.attach_customer(org.id, gateway.customer_id)
      ledger.update(gateway.subscription(gateway.subscription_id))
      target, secret, smart_token = ledger.register(actor, "https://queues.example")
      smart_token.should start_with("jq_lic_")
      ledger.identity_runtime.clients.authorized?(target.id.to_s, secret).should be_true
      http_app = Azu::App.new
      http_app.router.mount_authly
      http_client = Azu::Testing::Client.new(http_app, [PL::CP::ApiBoundary.new] of HTTP::Handler)
      begin
        verifier = Random::Secure.urlsafe_base64(48)
        challenge = Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false)
        callback = ledger.authorize_oidc(actor, target.id, browser, challenge, Random::Secure.urlsafe_base64(32), target.callback, "selfhost:operate", "")
        headers = HTTP::Headers{"Authorization" => "Basic #{Base64.strict_encode("#{target.id}:#{secret}")}", "Content-Type" => "application/x-www-form-urlencoded"}
        params = URI::Params{"grant_type" => "authorization_code", "code" => URI.parse(callback).query_params["code"], "code_verifier" => verifier, "redirect_uri" => target.callback}
        granted = http_client.post("/oauth/token", headers: headers, body: params.to_s)
        granted.status_code.should eq(200)
        access = JSON.parse(granted.body)["access_token"].as_s
        inspection = http_client.post("/oauth/introspect", headers: headers, body: URI::Params{"token" => access, "nonce" => Random::Secure.urlsafe_base64(32)}.to_s)
        JSON.parse(inspection.body)["identity"]["organization_id"].as_s.should eq(org.id.to_s)
        JSON.parse(inspection.body)["active"].as_bool.should be_true
        replayed = http_client.post("/oauth/token", headers: headers, body: params.to_s)
        replayed.status_code.should eq(400)
        JSON.parse(replayed.body)["error"].as_s.should eq("invalid_grant")
        http_client.post("/oauth/revoke", headers: headers, body: URI::Params{"token" => access, "nonce" => Random::Secure.urlsafe_base64(32)}.to_s).status_code.should eq(200)
        revoked = http_client.post("/oauth/introspect", headers: headers, body: URI::Params{"token" => access, "nonce" => Random::Secure.urlsafe_base64(32)}.to_s)
        JSON.parse(revoked.body)["active"].as_bool.should be_false
      ensure
        http_client.close
      end

      ledger.identity_runtime.clients.authorized?(target.id.to_s, "b" * 64).should be_false
      expect_raises(PL::L::Failure, "deployment_not_found") { ledger.deployment(actor.copy_with(organization_id: other.id), target.id) }
      expect_raises(PL::L::Failure, "organization_credential_required") { ledger.deployment(actor.copy_with(restricted: true), target.id) }
      %w[http://queues.example https://user:pass@queues.example https://queues.example/path https://queues.example?x=1].each do |origin|
        expect_raises(PL::L::Failure) { PL::L.origin(origin) }
      end
    end

    it "handles heartbeat telemetry updates and renewed token issuance" do
      target = ledger.deployments(org.id).first

      # Rotate secret so we have plaintext secret
      _rotated, new_secret, new_token = ledger.rotate_secret(actor, target.id)
      new_token.should start_with("jq_lic_")

      # Successful heartbeat
      hb = ledger.heartbeat(target.id, new_secret, target.origin, 8, "2.1.0")
      hb.status.should eq("active")
      hb.license_key.not_nil!.should start_with("jq_lic_")
      hb.tier.should eq("starter")
      hb.max_users.should eq(5)

      # Check database telemetry
      dep = ledger.deployment(actor, target.id)
      dep.reported_users.should eq(8)
      dep.reported_version.should eq("2.1.0")
      dep.last_heartbeat_at.should_not be_nil

      # Invalid secret fails heartbeat
      expect_raises(PL::L::Failure, "unauthorized") do
        ledger.heartbeat(target.id, "0" * 64, target.origin, 1, "1.0.0")
      end
    end

    it "consumes an exact-callback PKCE code once and applies current membership and revocation" do
      target = ledger.deployments(org.id).first
      verifier = Random::Secure.urlsafe_base64(48)
      challenge = Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false)
      state_value = Random::Secure.urlsafe_base64(32)
      expect_raises(PL::L::Failure, "invalid_authorization_request") { ledger.authorize_oidc(actor, target.id, browser, challenge, state_value, "https://evil.example/callback", "selfhost:operate", "") }
      callback_url = ledger.authorize_oidc(actor, target.id, browser, challenge, state_value, target.callback, "selfhost:operate", "")
      code = URI.parse(callback_url).query_params["code"]
      expect_raises(Authly::Error) { ledger.identity_runtime.exchange_deployment_code(target.id.to_s, "", code, "wrong" * 12, target.callback) }
      token = JSON.parse(ledger.identity_runtime.exchange_deployment_code(target.id.to_s, "", code, verifier, target.callback))["access_token"].as_s
      expect_raises(Authly::Error) { ledger.identity_runtime.exchange_deployment_code(target.id.to_s, "", code, verifier, target.callback) }
      JSON.parse(ledger.identity_runtime.introspect_token(target.id.to_s, token))["identity"]["role"].as_s.should eq("admin")
      state.organizations.grant(org.id, account, PL::T::Role::Viewer)
      JSON.parse(ledger.identity_runtime.introspect_token(target.id.to_s, token))["identity"]["role"].as_s.should eq("viewer")
      state.organizations.grant(org.id, account, PL::T::Role::Admin)
      ledger.identity_runtime.revoke_token(target.id.to_s, token)
      JSON.parse(ledger.identity_runtime.introspect_token(target.id.to_s, token))["active"].as_bool.should be_false
    end

    it "handles duplicate and out-of-order Stripe deliveries from canonical evidence, not event status" do
      before = gateway.reads
      event = JSON.parse({id: "evt_#{UUID.random.to_s.delete('-')}", type: "customer.subscription.updated", data: {object: {customer: gateway.customer_id, id: gateway.subscription_id, status: "active"}}}.to_json)
      gateway.eligible = false
      2.times { billing.event(event) }
      gateway.reads.should eq(before + 1)
      ledger.eligible?(org.id).should be_false
      gateway.eligible = true
      event = JSON.parse({id: "evt_#{UUID.random.to_s.delete('-')}", type: "invoice.paid", data: {object: {customer: gateway.customer_id, subscription: gateway.subscription_id, paid: false}}}.to_json)
      billing.event(event)
      ledger.eligible?(org.id).should be_true
      # A stale paid event cannot grant access when canonical Stripe is past due.
      gateway.eligible = false
      billing.event(JSON.parse({id: "evt_#{UUID.random.to_s.delete('-')}", type: "invoice.paid", data: {object: {customer: gateway.customer_id, subscription: gateway.subscription_id, paid: true}}}.to_json))
      ledger.eligible?(org.id).should be_false
      gateway.eligible = true
      ledger.update(gateway.subscription(gateway.subscription_id))
    end

    it "serializes canonical reads for one customer and invalidates evidence on provider failure" do
      active = 0
      maximum = 0
      entered = ::Channel(Nil).new(2)
      release = ::Channel(Nil).new(2)
      completed = ::Channel(Exception?).new(2)
      2.times do
        spawn do
          begin
            ledger.process_event("evt_#{UUID.random.to_s.delete('-')}", gateway.customer_id, gateway.subscription_id) do |id|
              active += 1
              maximum = Math.max(maximum, active)
              entered.send(nil)
              release.receive
              active -= 1
              gateway.subscription(id)
            end
            completed.send(nil)
          rescue ex
            completed.send(ex)
          end
        end
      end
      entered.receive
      sleep 10.milliseconds
      active.should eq(1)
      release.send(nil)
      entered.receive
      release.send(nil)
      2.times { completed.receive.should be_nil }
      maximum.should eq(1)
      failed_event = "evt_#{UUID.random.to_s.delete('-')}"
      expect_raises(PL::L::Failure, "billing_unavailable") do
        ledger.process_event(failed_event, gateway.customer_id, gateway.subscription_id) { |_| raise PL::L::Failure.new(503, "billing_unavailable") }
      end
      ledger.event_seen?(failed_event).should be_false
      ledger.eligible?(org.id).should be_false
      gateway.eligible = true
      billing.refresh(org.id).should be_true
    end

    it "revokes access on deployment disable and rotates a re-registered origin" do
      target = ledger.deployments(org.id).first
      ledger.disable(actor, target.id)
      ledger.identity_runtime.clients.authorized?(target.id.to_s, "b" * 64).should be_false
      restored, secret, restored_token = ledger.register(actor, target.origin)
      restored.id.should eq(target.id)
      restored_token.should start_with("jq_lic_")
      ledger.identity_runtime.clients.authorized?(restored.id.to_s, secret).should be_true
    end

    it "supports Platform Creator features and protects manual overrides" do
      # Platform admin check
      ledger.platform_admin?(account).should be_false
      db.exec("UPDATE accounts SET platform_admin=true WHERE id=$1", account)
      ledger.platform_admin?(account).should be_true

      # Platform organizations listing
      orgs = ledger.platform_organizations
      orgs.any? { |o| o.id == org.id }.should be_true

      # Platform manual override
      override_req = PL::CP::PlatformLicenseOverrideRequest.new(
        tier: "enterprise",
        state: "active",
        max_users: 75,
        max_deployments: 12,
        sso_allowed: true,
        paid_until: Time.utc + 365.days
      )
      ledger.platform_override_license(org.id, override_req)

      row = db.query_one(
        "SELECT tier, max_users, max_deployments, sso_allowed, manual_override FROM billing_accounts WHERE organization_id=$1",
        org.id,
        as: {String, Int32, Int32, Bool, Bool}
      )
      row.should eq({"enterprise", 75, 12, true, true})

      # Stripe reconciliation does NOT overwrite manual override
      stale_event = JSON.parse({id: "evt_#{UUID.random.to_s.delete('-')}", type: "customer.subscription.updated", data: {object: {customer: gateway.customer_id, id: gateway.subscription_id, status: "past_due"}}}.to_json)
      billing.event(stale_event)
      row_protected = db.query_one(
        "SELECT tier, manual_override FROM billing_accounts WHERE organization_id=$1",
        org.id,
        as: {String, Bool}
      )
      row_protected.should eq({"enterprise", true})

      # Platform deployments listing and global disable/enable
      target = ledger.deployments(org.id).first
      deps = ledger.platform_deployments
      deps.any? { |d| d.id == target.id }.should be_true

      ledger.platform_set_deployment_disabled(target.id, true)
      ledger.deployments(org.id).find { |d| d.id == target.id }.not_nil!.disabled.should be_true

      ledger.platform_set_deployment_disabled(target.id, false)
      ledger.deployments(org.id).find { |d| d.id == target.id }.not_nil!.disabled.should be_false

      # CLI platform:grant-license execution
      cli_out = IO::Memory.new
      cli_status = PL::CP::CLI.run(["platform:grant-license", org.id.to_s, "team", "180"], stdout: cli_out)
      cli_status.should eq(0)
      cli_row = db.query_one(
        "SELECT tier, max_users, max_deployments, sso_allowed, manual_override FROM billing_accounts WHERE organization_id=$1",
        org.id,
        as: {String, Int32, Int32, Bool, Bool}
      )
      cli_row.should eq({"team", 25, 3, true, true})
    end

    it "refuses customer self-service sign-up unless JOOBQUI_SIGNUP_POLICY is open" do
      closed = PL::CP::PasswordLogin.new(db, limiter, directory, PL::CP::PostgresBrowserSessions.new(db))
      closed.signup_open?.should be_false
      email = "closed-cust-#{UUID.random}@example.test"
      expect_raises(PL::CP::ApiFailure, "sign_up_closed") do
        closed.signup(email, "custuser", "StrongSecretPassw0rd!", "Closed Company", nil, "127.0.0.1")
      end
      db.query_one("SELECT count(*) FROM accounts WHERE email=$1", email, as: Int64).should eq(0)

      app = Azu::App.new
      PL::CP.register_api(app)
      app.routes { endpoint PL::CP::CustomerSignUpEndpoint.new(closed) }
      client = Azu::Testing::Client.new(app, [PL::CP::ApiBoundary.new] of HTTP::Handler)
      response = client.post("/auth/signup", body: {email: email, username: "custuser", password: "StrongSecretPassw0rd!", organization_name: "Closed Company"}.to_json, headers: HTTP::Headers{"Content-Type" => "application/json", "X-Requested-With" => "joobqui"})
      response.status_code.should eq(403)
      JSON.parse(response.body)["error"]["code"].as_s.should eq("sign_up_closed")
      db.query_one("SELECT count(*) FROM accounts WHERE email=$1", email, as: Int64).should eq(0)
    end

    it "handles customer self-service sign-up when the policy is open" do
      login = PL::CP::PasswordLogin.new(db, limiter, directory, PL::CP::PostgresBrowserSessions.new(db), signup_open: true)
      new_email = "new-cust-#{UUID.random}@example.test"
      cookie, body = login.signup(new_email, "custuser", "StrongSecretPassw0rd!", "My New Company", nil, "127.0.0.1")
      resp = JSON.parse(body)
      new_acc = resp["account_id"].as_i64
      new_org = UUID.new(resp["organization_id"].as_s)

      # Account created and verified active
      db.query_one("SELECT active FROM accounts WHERE id=$1", new_acc, as: Bool).should be_true

      # Organization membership is admin
      db.query_one("SELECT role FROM organization_memberships WHERE organization_id=$1 AND account_id=$2", new_org, new_acc, as: String).should eq("admin")

      # Duplicate email is rejected
      expect_raises(PL::CP::ApiFailure, "email_already_registered") do
        login.signup(new_email, "custuser2", "StrongSecretPassw0rd!", "Another Company", nil, "127.0.0.1")
      end
    end

    it "invalidates licensed credentials when an organization membership is removed" do
      target = ledger.deployments(org.id).first
      verifier = Random::Secure.urlsafe_base64(48)
      challenge = Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false)
      callback = ledger.authorize_oidc(actor, target.id, browser, challenge, Random::Secure.urlsafe_base64(32), target.callback, "selfhost:operate", "")
      access = JSON.parse(ledger.identity_runtime.exchange_deployment_code(target.id.to_s, "", URI.parse(callback).query_params["code"], verifier, target.callback))["access_token"].as_s
      JSON.parse(ledger.identity_runtime.introspect_token(target.id.to_s, access))["active"].as_bool.should be_true
      db.exec("DELETE FROM organization_memberships WHERE organization_id=$1 AND account_id=$2", org.id, account)
      JSON.parse(ledger.identity_runtime.introspect_token(target.id.to_s, access))["active"].as_bool.should be_false
      db.query_one("SELECT count(*) FROM licensed_access_tokens WHERE organization_id=$1 AND account_id=$2", org.id, account, as: Int64).should eq(0)
      state.organizations.grant(org.id, account, PL::T::Role::Admin)
    end

    it "authenticates SaaS passwords without creating browser-visible source tokens" do
      login = PL::CP::PasswordLogin.new(db, limiter, directory, PL::CP::PostgresBrowserSessions.new(db))
      email = db.query_one("SELECT email FROM accounts WHERE id=$1", account, as: String)
      cookie, body = login.call(email, password, org.id.to_s, "127.0.0.1")
      JSON.parse(body)["account_id"].as_i64.should eq(account)
      auth = PL::CP::PostgresAuthenticator.new(db)
      auth.authenticate(cookie, org.id.to_s).not_nil!.account_id.should eq(account)
      expect_raises(PL::CP::ApiFailure, "invalid_credentials") { login.call(email, "wrong", org.id.to_s, "127.0.0.1") }
      db.exec("UPDATE accounts SET mfa_enabled=true WHERE id=$1", account)
      expect_raises(PL::CP::ApiFailure, "invalid_credentials") { login.call(email, password, org.id.to_s, "127.0.0.1") }
      db.exec("UPDATE accounts SET mfa_enabled=false WHERE id=$1", account)
      limiter.enabled = false
      expect_raises(PL::CP::ApiFailure, "rate_limited") { login.call(email, password, org.id.to_s, "127.0.0.1") }
      limiter.enabled = true
    end
  end
end
