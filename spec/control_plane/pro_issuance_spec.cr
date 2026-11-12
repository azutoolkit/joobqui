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

alias PI = ProIssuanceSpec

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  ENV["DATABASE_URL"] = url

  describe "Pro entitlement issuance (PostgreSQL)" do
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=12")
    PI::CP::Migrations.run(db)
    state = PI::CP::PostgresControlState.new(db, ControlPlaneSpec.box)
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

    it "issues a 14-day trial once per organization, refusing a second trial" do
      org = state.organizations.create("pro-trial-#{UUID.random}", "Trial org")
      ledger, ring = PI.issuing_ledger(db)
      first = ledger.issue_account_pro_token(org.id, "trial", "account:1")
      first[:type].should eq("trial")
      claims = PI::L::ProToken.verify?(first[:token], ring).not_nil!
      claims.type.trial?.should be_true
      ((claims.expires_at - Time.utc).total_days).round.should eq(14)
      expect_raises(PI::L::Failure) { ledger.issue_account_pro_token(org.id, "trial", "account:1") }
    end
  end

  describe "Platform Pro endpoints authorization (PostgreSQL)" do
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=12")
    PI::CP::Migrations.run(db)
    state = PI::CP::PostgresControlState.new(db, ControlPlaneSpec.box)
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
      environment = state.environments.create(org.id, "authz-#{Random::Secure.hex(3)}", "Scoped", "secret")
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
else
  STDERR.puts "Pro issuance specs skipped: set CONTROL_TEST_DATABASE_URL to an isolated database."
end
