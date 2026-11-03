require "./jobs_spec"
require "../../src/services/licensing/billing"
require "../../src/endpoints/control_plane/licensing_endpoints"
require "../../src/services/control_plane/password_login"

module PaidLicenseSpec
  alias L = JoobQUI::Licensing
  alias CP = JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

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

    def checkout(customer_id : String, organization_id : UUID, key : String) : String
      "https://checkout.stripe.com/c/pay/test"
    end

    def portal(customer_id : String) : String
      "https://billing.stripe.com/p/session/test"
    end

    def subscription(id : String) : L::Subscription
      @reads += 1
      L::Subscription.new(customer_id, id, eligible ? "active" : "past_due", Time.utc + 30.days, eligible)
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
    limiter = TenantJobSpec::Limit.new
    directory = PL::CP::ConsoleDirectory.new(PL::CP::PostgresOrganizationsReader.new(db), state.environments)
    Spec.after_suite { db.close }

    it "denies unpaid organizations and viewers, and binds client credentials to one organization" do
      expect_raises(PL::L::Failure, "paid_license_required") { ledger.register(actor, "https://queues.example") }
      expect_raises(PL::L::Failure, "admin_required") { ledger.register(viewer, "https://queues.example") }
      ledger.attach_customer(org.id, gateway.customer_id)
      ledger.update(gateway.subscription(gateway.subscription_id))
      target, secret = ledger.register(actor, "https://queues.example")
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
      restored, secret = ledger.register(actor, target.origin)
      restored.id.should eq(target.id)
      ledger.identity_runtime.clients.authorized?(restored.id.to_s, secret).should be_true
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
