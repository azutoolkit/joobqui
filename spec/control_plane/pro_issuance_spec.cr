require "./support"

# Pro entitlement issuance against PostgreSQL: the ledger mints a Pro token on heartbeat, honours the per-customer
# TTL and the cap, stops after revocation, records usage with anomaly flags, and the platform endpoints are
# platform-admin only.
module ProIssuanceSpec
  alias L = JoobQUI::Licensing
  alias CP = JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

  # A ledger wired with a throwaway Pro signing key, and the ring that verifies its tokens.
  def self.issuing_ledger(db, grace_days = 7) : {L::Ledger, Hash(String, Bytes)}
    seed = Random::Secure.random_bytes(32)
    pub = L::Ed25519.public_key_for(seed)
    key = L::ProSigningKey::Key.new(seed, "pro-spec")
    {L::Ledger.new(db, grace_days: grace_days, pro_issuer: L::ProIssuer.new(key)), {"pro-spec" => pub}}
  end

  # Marks an organization paid and active, with the given paid_until and optional per-customer TTL.
  def self.activate(db, org : UUID, paid_until : Time, ttl_days : Int32? = nil)
    db.exec(
      "INSERT INTO billing_accounts(organization_id, customer_id, state, tier, max_users, max_deployments, sso_allowed, manual_override, paid_until, verified_at, pro_key_ttl_days) " \
      "VALUES ($1,$2,'active','enterprise',0,3,true,true,$3,now(),$4) " \
      "ON CONFLICT(organization_id) DO UPDATE SET state='active', tier='enterprise', max_deployments=3, paid_until=EXCLUDED.paid_until, manual_override=true, verified_at=now(), pro_key_ttl_days=EXCLUDED.pro_key_ttl_days",
      org, L::Ledger.manual_customer(org), paid_until, ttl_days
    )
  end
end

module ProIssuanceSpec
  class Mailer < JoobQUI::SmtpClient
    getter sent = [] of {String, String, String}

    def initialize
      super("localhost", 25, "", "", "noreply@example.test", "Test")
    end

    def deliver(to : String, subject : String, html_body : String, text_body : String? = nil) : Nil
      sent << {to, subject, text_body.to_s}
    end
  end

  class AllowAll < CP::RateLimiter
    def allow?(bucket : String, limit : Int32, seconds : Int32 = 60) : Bool
      true
    end
  end
end

alias PI = ProIssuanceSpec

describe JoobQUI::Licensing::CheckoutMode do
  it "is open unless JOOBQUI_CHECKOUT_MODE says closed, and refuses anything else" do
    PI::L::CheckoutMode.open?({} of String => String).should be_true
    PI::L::CheckoutMode.open?({"JOOBQUI_CHECKOUT_MODE" => " Open "}).should be_true
    PI::L::CheckoutMode.open?({"JOOBQUI_CHECKOUT_MODE" => "closed"}).should be_false
    expect_raises(ArgumentError, "must be open or closed") { PI::L::CheckoutMode.open?({"JOOBQUI_CHECKOUT_MODE" => "waitlist"}) }
  end
end

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  ENV["DATABASE_URL"] = url

  describe "Pro entitlement issuance (PostgreSQL)" do
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=12")
    PI::CP::Migrations.run(db)
    state = PI::CP::PostgresControlState.new(db)
    Spec.after_suite { db.close }

    # One paid org + registered deployment, returning {org, deployment_id, secret, ledger, ring}.
    register = ->(paid_until : Time, ttl : Int32?) do
      org = state.organizations.create("pro-#{UUID.random}", "Pro org")
      account = ControlPlaneSpec.account(db, "pro-admin")
      state.organizations.grant(org.id, account, PI::T::Role::Admin)
      PI.activate(db, org.id, paid_until, ttl)
      ledger, ring = PI.issuing_ledger(db)
      actor = PI::L::Actor.new(org.id, account, "admin")
      deployment, secret, _ = ledger.register(actor, "https://pro-#{UUID.random}.example", "prod")
      {org.id, deployment.id, secret, ledger, ring}
    end

    it "mints a verified paid Pro token on a successful heartbeat" do
      org, dep, secret, ledger, ring = register.call(Time.utc + 30.days, nil)
      ent = ledger.heartbeat(deployment_id: dep, secret: secret, origin: "https://x.example", active_users: 1, version: "1.0")
      ent.pro_license_key.should_not be_nil
      claims = PI::L::ProToken.verify?(ent.pro_license_key, ring).not_nil!
      claims.type.paid?.should be_true
      claims.subject.should eq(org.to_s)
      claims.deployment.should eq(dep.to_s) # bound to the deployment that checked in
      claims.servers.should eq(3)
    end

    it "caps the Pro token exp at paid_until + grace and honours a shorter per-customer TTL" do
      paid_until = Time.utc + 12.hours
      _, dep, secret, ledger, ring = register.call(paid_until, nil) # default TTL (8 days) > cap (7.5 days)
      claims = PI::L::ProToken.verify?(ledger.heartbeat(deployment_id: dep, secret: secret, origin: "https://x.example", active_users: 0, version: "1").pro_license_key, ring).not_nil!
      claims.expires_at.should be_close(paid_until + 7.days, 3.seconds)

      _, dep2, secret2, ledger2, ring2 = register.call(Time.utc + 365.days, 5) # TTL 5 days < cap
      claims2 = PI::L::ProToken.verify?(ledger2.heartbeat(deployment_id: dep2, secret: secret2, origin: "https://x.example", active_users: 0, version: "1").pro_license_key, ring2).not_nil!
      ((claims2.expires_at - Time.utc).total_days).round.should eq(5)
    end

    it "issues Pro keys for 8 days by default: the licence's 7-day grace plus one" do
      PI::L::ProIssuer.default_ttl_days({} of String => String).should eq(8)
      PI::L::ProIssuer.default_ttl_days({"JOOBQUI_PRO_KEY_TTL_DAYS" => "30"}).should eq(30)
      _, dep, secret, ledger, ring = register.call(Time.utc + 365.days, nil)
      claims = PI::L::ProToken.verify?(ledger.heartbeat(deployment_id: dep, secret: secret, origin: "https://x.example", active_users: 0, version: "1").pro_license_key, ring).not_nil!
      ((claims.expires_at - Time.utc).total_days).round.should eq(8)
    end

    it "applies a TTL change only to newly issued keys" do
      org, dep, secret, ledger, ring = register.call(Time.utc + 365.days, 30)
      first = PI::L::ProToken.verify?(ledger.heartbeat(deployment_id: dep, secret: secret, origin: "https://x.example", active_users: 0, version: "1").pro_license_key, ring).not_nil!
      ((first.expires_at - Time.utc).total_days).round.should eq(30)
      ledger.platform_set_pro_key_ttl(org, 3)
      second = PI::L::ProToken.verify?(ledger.heartbeat(deployment_id: dep, secret: secret, origin: "https://x.example", active_users: 0, version: "1").pro_license_key, ring).not_nil!
      ((second.expires_at - Time.utc).total_days).round.should eq(3)
    end

    it "issues no Pro token once the deployment's Pro entitlement is revoked" do
      _, dep, secret, ledger, _ = register.call(Time.utc + 30.days, nil)
      ledger.heartbeat(deployment_id: dep, secret: secret, origin: "https://x.example", active_users: 0, version: "1").pro_license_key.should_not be_nil
      ledger.platform_set_pro_revoked(dep, true)
      ent = ledger.heartbeat(deployment_id: dep, secret: secret, origin: "https://x.example", active_users: 0, version: "1")
      ent.eligible.should be_true       # Core/licence still works
      ent.pro_license_key.should be_nil # Pro is off
      ledger.platform_set_pro_revoked(dep, false)
      ledger.heartbeat(deployment_id: dep, secret: secret, origin: "https://x.example", active_users: 0, version: "1").pro_license_key.should_not be_nil
    end

    it "records usage and flags more instances than licensed servers" do
      # The listing is capped and ordered by deployment id; earlier runs leave rows in this throwaway database.
      db.exec("DELETE FROM pro_usage_reports")
      org, dep, secret, ledger, _ = register.call(Time.utc + 30.days, nil) # max_deployments (servers) = 3
      4.times do |i|
        ledger.heartbeat(deployment_id: dep, secret: secret, origin: "https://x.example", active_users: 1, version: "1", instance_id: "inst-#{i}", worker_count: 2, pro_features: "workflows,batches")
      end
      reports = ledger.pro_usage_reports.select { |r| r.deployment_id == dep }
      reports.size.should eq(4)
      reports.all? { |r| r.flags.includes?("instances_exceed_servers") }.should be_true
      reports.first.worker_count.should eq(2)
      reports.first.features.should contain("workflows")
    end

    it "flags Pro feature usage reported without an entitlement" do
      # The listing is capped and ordered by deployment id; earlier runs leave rows in this throwaway database.
      db.exec("DELETE FROM pro_usage_reports")
      _, dep, secret, ledger, _ = register.call(Time.utc + 30.days, nil)
      ledger.platform_set_pro_revoked(dep, true)
      ledger.heartbeat(deployment_id: dep, secret: secret, origin: "https://x.example", active_users: 1, version: "1", instance_id: "sneaky", worker_count: 1, pro_features: "workflows")
      report = ledger.pro_usage_reports.find { |r| r.deployment_id == dep && r.instance_id == "sneaky" }.not_nil!
      report.flags.should contain("pro_without_entitlement")
    end

    it "requires the organization to exist to set a TTL" do
      expect_raises(PI::L::Failure) { ledger_any = PI.issuing_ledger(db)[0]; ledger_any.platform_set_pro_key_ttl(UUID.random, 10) }
    end

    it "issues no developer Pro key: only the trial exists" do
      org = state.organizations.create("pro-dev-#{UUID.random}", "Dev org")
      ledger, _ring = PI.issuing_ledger(db)
      error = expect_raises(PI::L::Failure) { ledger.issue_account_pro_token(org.id, "developer", "account:1") }
      error.code.should eq("invalid_pro_key_type")
    end

    it "starts a 14-day trial once per organization: a licence for one server, whose Pro key is bound to it and renewed a day at a time" do
      org = state.organizations.create("pro-trial-#{UUID.random}", "Trial org")
      admin = ControlPlaneSpec.account(db, "trial-admin")
      state.organizations.grant(org.id, admin, PI::T::Role::Admin)
      ledger, ring = PI.issuing_ledger(db)
      ledger.eligible?(org.id).should be_false

      started = ledger.issue_account_pro_token(org.id, "trial", "account:#{admin}")
      started[:token].should be_nil # no key to copy: an unbound key ran anywhere, for as long as the host clock said
      started[:type].should eq("trial")
      ((started[:expires_at] - Time.utc).total_days).round.should eq(14)
      ledger.trial?(org.id).should be_true
      # Licensed like a paid organization, with nothing for Stripe to verify.
      db.exec("UPDATE billing_accounts SET verified_at=now()-interval '1 hour' WHERE organization_id=$1", org.id)
      ledger.eligible?(org.id).should be_true
      db.query_one("SELECT state, tier, max_deployments, manual_override, subscription_id FROM billing_accounts WHERE organization_id=$1", org.id, as: {String, String, Int32, Bool, String?}).should eq({"active", "pro", 1, false, nil})

      # The server connects and checks in like a paid one. Its Pro key is a trial key that names it and lasts a day.
      actor = PI::L::Actor.new(org.id, admin, "admin")
      deployment, secret, _ = ledger.register(actor, "https://trial-#{UUID.random}.example", "trial")
      checked = ledger.heartbeat(deployment_id: deployment.id, secret: secret, origin: deployment.origin, active_users: 0, version: "1")
      {checked.status, checked.tier}.should eq({"active", "pro"})
      key = PI::L::ProToken.verify?(checked.pro_license_key, ring).not_nil!
      key.type.trial?.should be_true
      key.deployment.should eq(deployment.id.to_s)
      (key.expires_at - Time.utc).should be <= PI::L::Ledger::TRIAL_KEY_TTL + 1.minute
      (key.expires_at - Time.utc).should be > 23.hours

      # One server, one trial.
      expect_raises(PI::L::Failure, "deployment_limit_reached") { ledger.register(actor, "https://second-#{UUID.random}.example", "second") }
      expect_raises(PI::L::Failure, "pro_trial_already_used") { ledger.issue_account_pro_token(org.id, "trial", "account:#{admin}") }

      # On its last day the key ends with the trial, not a day later.
      db.exec("UPDATE billing_accounts SET trial_until=now()+interval '2 hours', paid_until=now()+interval '2 hours' WHERE organization_id=$1", org.id)
      last = PI::L::ProToken.verify?(ledger.heartbeat(deployment_id: deployment.id, secret: secret, origin: deployment.origin, active_users: 0, version: "1").pro_license_key, ring).not_nil!
      (last.expires_at - Time.utc).should be <= 2.hours + 1.minute

      # Over: the portal's clock decides, the check-in is refused and nothing renews the key.
      db.exec("UPDATE billing_accounts SET trial_until=now()-interval '1 minute', paid_until=now()-interval '1 minute' WHERE organization_id=$1", org.id)
      expect_raises(PI::L::Failure, "subscription_unpaid") { ledger.heartbeat(deployment_id: deployment.id, secret: secret, origin: deployment.origin, active_users: 0, version: "1") }
      {ledger.trial?(org.id), ledger.eligible?(org.id)}.should eq({false, false})
      expect_raises(PI::L::Failure, "pro_trial_already_used") { ledger.issue_account_pro_token(org.id, "trial", "account:#{admin}") }
    end

    it "gives no trial to an organization that already has a licence, and leaves that licence alone" do
      org = state.organizations.create("pro-trial-paid-#{UUID.random}", "Paid org")
      PI.activate(db, org.id, Time.utc + 30.days, nil)
      ledger, _ = PI.issuing_ledger(db)
      expect_raises(PI::L::Failure, "subscription_already_active") { ledger.issue_account_pro_token(org.id, "trial", "account:1") }
      db.query_one("SELECT trial_until, pro_trial_issued_at FROM billing_accounts WHERE organization_id=$1", org.id, as: {Time?, Time?}).should eq({nil, nil})
      ledger.trial?(org.id).should be_false
    end

    it "ends a trial by a paid subscription, never by an unpaid one" do
      org = state.organizations.create("pro-trial-buy-#{UUID.random}", "Buying org")
      ledger, _ = PI.issuing_ledger(db)
      ledger.issue_account_pro_token(org.id, "trial", "account:1")
      customer = "cus_#{UUID.random.to_s.delete('-')}"
      sub = "sub_#{UUID.random.to_s.delete('-')}"
      ledger.attach_customer(org.id, customer)

      # Checkout was opened and not finished (Stripe reports an incomplete subscription): the trial goes on.
      ledger.update(PI::L::Subscription.new(customer, sub, "incomplete", Time.utc + 30.days, false, "pro"))
      {ledger.trial?(org.id), ledger.eligible?(org.id)}.should eq({true, true})

      # Paid: the subscription is the licence now, and the trial is over.
      ledger.update(PI::L::Subscription.new(customer, sub, "active", Time.utc + 30.days, true, "pro"))
      ledger.trial?(org.id).should be_false
      db.query_one("SELECT state, subscription_id, trial_until FROM billing_accounts WHERE organization_id=$1", org.id, as: {String, String?, Time?}).should eq({"active", sub, nil})
      ledger.eligible?(org.id).should be_true
    end
  end

  describe "Platform Pro endpoints authorization (PostgreSQL)" do
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=12")
    PI::CP::Migrations.run(db)
    state = PI::CP::PostgresControlState.new(db)
    org = state.organizations.create("pro-authz-#{UUID.random}", "Authz")
    normal_admin = ControlPlaneSpec.account(db, "admin")
    platform = ControlPlaneSpec.account(db, "platform")
    state.organizations.grant(org.id, normal_admin, PI::T::Role::Admin)
    state.organizations.grant(org.id, platform, PI::T::Role::Admin)
    db.exec("UPDATE accounts SET platform_admin=true WHERE id=$1", platform)
    PI.activate(db, org.id, Time.utc + 30.days, nil)
    ledger, _ring = PI.issuing_ledger(db)
    deployment, _secret, _ = ledger.register(PI::L::Actor.new(org.id, platform, "admin"), "https://authz-#{UUID.random}.example", "prod")

    auth = PI::CP::PostgresAuthenticator.new(db)
    normal_headers = ControlPlaneSpec.headers(auth.issue(org.id, normal_admin))
    platform_headers = ControlPlaneSpec.headers(auth.issue(org.id, platform))

    app = Azu::App.new
    app.routes do
      endpoint PI::CP::PlatformProKeyTtlEndpoint.new(ledger)
      endpoint PI::CP::PlatformProRevokeEndpoint.new(ledger)
      endpoint PI::CP::PlatformProRestoreEndpoint.new(ledger)
      endpoint PI::CP::PlatformProUsageEndpoint.new(ledger)
    end
    client = Azu::Testing::Client.new(app, PI::CP.api_handlers(PI::CP::PostgresReadiness.new(db), "m" * 32, auth))
    Spec.after_suite { client.close; db.close }

    it "forbids a non-platform-admin from changing the Pro key TTL" do
      client.patch("/v1/platform/organizations/#{org.id}/pro-key-ttl", headers: normal_headers, body: {pro_key_ttl_days: 10}.to_json).status_code.should eq(403)
    end

    it "forbids a non-platform-admin from revoking Pro" do
      client.post("/v1/platform/deployments/#{deployment.id}/pro/revoke", headers: normal_headers, body: "{}").status_code.should eq(403)
    end

    it "lets the platform admin set the TTL and revoke/restore Pro" do
      client.patch("/v1/platform/organizations/#{org.id}/pro-key-ttl", headers: platform_headers, body: {pro_key_ttl_days: 10}.to_json).status_code.should eq(200)
      db.query_one("SELECT pro_key_ttl_days FROM billing_accounts WHERE organization_id=$1", org.id, as: Int32?).should eq(10)
      client.post("/v1/platform/deployments/#{deployment.id}/pro/revoke", headers: platform_headers, body: "{}").status_code.should eq(200)
      db.query_one("SELECT pro_revoked_at IS NOT NULL FROM licensed_deployments WHERE id=$1", deployment.id, as: Bool).should be_true
      client.post("/v1/platform/deployments/#{deployment.id}/pro/restore", headers: platform_headers, body: "{}").status_code.should eq(200)
      client.get("/v1/platform/pro-usage", headers: platform_headers).status_code.should eq(200)
    end

    it "does not lend platform powers to the platform admin's environment-scoped token" do
      environment = ControlPlaneSpec.environment(db, org.id, "authz-#{Random::Secure.hex(3)}")
      scoped = ControlPlaneSpec.headers(auth.issue(org.id, platform, environment.id))
      client.get("/v1/platform/pro-usage", headers: scoped).status_code.should eq(403)
      client.post("/v1/platform/deployments/#{deployment.id}/pro/revoke", headers: scoped, body: "{}").status_code.should eq(403)
      db.query_one("SELECT pro_revoked_at IS NULL FROM licensed_deployments WHERE id=$1", deployment.id, as: Bool).should be_true
    end

    it "does not lend platform powers to a machine client the platform admin owns" do
      human = PI::CP::Principal.new(org.id, platform, PI::T::Role::Admin)
      PI::CP.platform_admin?(ledger, human).should be_true
      machine = PI::CP::Principal.new(org.id, platform, PI::T::Role::Admin, kind: "machine", credential_id: UUID.random.to_s, scopes: %w[console:read console:write])
      PI::CP.platform_admin?(ledger, machine).should be_false
      PI::CP.platform_admin?(ledger, PI::CP::Principal.new(org.id, normal_admin, PI::T::Role::Admin)).should be_false
    end
  end
  describe "Trial mails and the checkout switch (PostgreSQL)" do
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=12")
    PI::CP::Migrations.run(db)
    state = PI::CP::PostgresControlState.new(db)
    Spec.after_suite { db.close }

    trial_org = ->(name : String) do
      org = state.organizations.create("#{name}-#{UUID.random}", "Trial #{name}")
      email = "#{UUID.random}@example.test"
      state.organizations.grant(org.id, ControlPlaneSpec.account(db, "#{name}-admin", email), PI::T::Role::Admin)
      state.organizations.grant(org.id, ControlPlaneSpec.account(db, "#{name}-viewer"), PI::T::Role::Viewer)
      {org.id, email}
    end

    it "mails the admins when the trial starts, three days before it ends and when it ends, each once" do
      org, email = trial_org.call("mails")
      mailer = PI::Mailer.new
      notices = PI::L::LicenceNotices.new(db, mailer, "https://portal.example", async: false)
      ledger, _ring = PI.issuing_ledger(db)
      ledger.notices = notices
      started = Time.utc(2027, 3, 1, 9, 0, 0)
      ledger.issue_account_pro_token(org, "trial", "account:1", started)[:token].should be_nil
      mailer.sent.map(&.[0]).should eq([email]) # admins only
      mailer.sent.first[1].should eq("Your 14-day JoobQ Pro trial has started")
      mailer.sent.first[2].should contain("2027-03-15")
      mailer.sent.first[2].should contain("https://portal.example/ui/licensing")
      mailer.sent.first[2].should contain("Sign in with JoobQ") # connect a server: there is no key to paste
      mailer.sent.first[2].should_not contain("JOOBQ_PRO_LICENSE")
      mailer.sent.clear

      sweeper = PI::L::TrialNotices.new(db, notices)
      mine = -> { mailer.sent.select { |sent| sent[0] == email }.map(&.[1]) }
      sweeper.sweep(started + 10.days)
      mine.call.should be_empty
      sweeper.sweep(started + 11.days + 1.minute)
      mine.call.should eq(["Your JoobQ Pro trial ends in 3 days"])
      sweeper.sweep(started + 12.days)
      mine.call.size.should eq(1) # not again
      sweeper.sweep(started + 14.days + 1.minute)
      mine.call.should eq(["Your JoobQ Pro trial ends in 3 days", "Your JoobQ Pro trial has ended"])
      sweeper.sweep(started + 15.days)
      mine.call.size.should eq(2)
    end

    it "mails nothing by date to an organization that paid, or about a trial that ended long ago" do
      mailer = PI::Mailer.new
      notices = PI::L::LicenceNotices.new(db, mailer, "https://portal.example", async: false)
      ledger, _ring = PI.issuing_ledger(db)
      started = Time.utc(2028, 5, 1, 9, 0, 0)
      paid, paid_email = trial_org.call("paid")
      ledger.issue_account_pro_token(paid, "trial", "account:1", started)
      PI.activate(db, paid, started + 400.days)
      old, old_email = trial_org.call("old")
      ledger.issue_account_pro_token(old, "trial", "account:1", started - 60.days)
      sweeper = PI::L::TrialNotices.new(db, notices)
      sweeper.sweep(started + 12.days)
      sweeper.sweep(started + 15.days)
      mailer.sent.count { |sent| sent[0].in?(paid_email, old_email) }.should eq(0)
      # Without SMTP nothing is claimed, so a later configuration still sends what is due.
      PI::L::TrialNotices.new(db, nil).sweep(started + 12.days).should eq(0)
    end

    it "tells the console the Stripe custom domain in the status, absent without one" do
      org, _email = trial_org.call("domain")
      account = db.query_one("SELECT account_id FROM organization_memberships WHERE organization_id=$1 AND role='admin'", org, as: Int64)
      ledger = PI::L::Ledger.new(db)
      auth = PI::CP::PostgresAuthenticator.new(db)
      # No billing service on purpose: the status reports the configured domain whether or not Stripe is wired.
      [{nil, nil}, {"pay.joobq.io", "pay.joobq.io"}].each do |configured, expected|
        app = Azu::App.new
        app.routes { endpoint PI::CP::LicensingSubscriptionEndpoint.new(ledger, nil, PI::AllowAll.new, true, configured) }
        client = Azu::Testing::Client.new(app, PI::CP.api_handlers(PI::CP::PostgresReadiness.new(db), "m" * 32, auth))
        begin
          status = JSON.parse(client.get("/v1/licensing", headers: ControlPlaneSpec.headers(auth.issue(org, account))).body)
          status["billing_domain"]?.try(&.as_s?).should eq(expected)
        ensure
          client.close
        end
      end
    end

    it "sells nothing while checkout is closed: 409 from checkout, and the status lists no plan" do
      org, _email = trial_org.call("closed")
      account = db.query_one("SELECT account_id FROM organization_memberships WHERE organization_id=$1 AND role='admin'", org, as: Int64)
      ledger = PI::L::Ledger.new(db)
      limiter = PI::AllowAll.new
      auth = PI::CP::PostgresAuthenticator.new(db)
      app = Azu::App.new
      app.routes do
        endpoint PI::CP::LicensingSubscriptionEndpoint.new(ledger, nil, limiter, false)
        endpoint PI::CP::LicensingCheckoutEndpoint.new(ledger, nil, limiter, false)
      end
      client = Azu::Testing::Client.new(app, PI::CP.api_handlers(PI::CP::PostgresReadiness.new(db), "m" * 32, auth))
      begin
        headers = ControlPlaneSpec.headers(auth.issue(org, account))
        refused = client.post("/v1/licensing/checkout", headers: headers, body: {tier: "pro", billing: "yearly"}.to_json)
        refused.status_code.should eq(409)
        JSON.parse(refused.body)["error"]["code"].should eq("checkout_not_open")
        status = JSON.parse(client.get("/v1/licensing", headers: headers).body)
        status["checkout_open"].as_bool.should be_false
        status["self_serve_tiers"].as_a.should be_empty
      ensure
        client.close
      end
    end
  end
else
  STDERR.puts "Pro issuance specs skipped: set CONTROL_TEST_DATABASE_URL to an isolated database."
end
