require "./support"

# The portal's half of keeping a licence with the server it was issued to: a reconnect changes the running server's
# credentials only once the new server redeemed its code, an admin cannot reach another organization's deployment,
# a deployment the platform disabled stays disabled, and the usage report flags instances running at the same time
# rather than every instance a deployment ever had.
module LicenceHijackSpec
  alias L = JoobQUI::Licensing
  alias CP = JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

  def self.activate(db, org : UUID, max_deployments : Int32 = 3)
    db.exec(
      "INSERT INTO billing_accounts(organization_id, customer_id, state, tier, max_users, max_deployments, sso_allowed, manual_override, paid_until, verified_at) " \
      "VALUES ($1,$2,'active','team',25,$3,true,true,now() + interval '30 days',now()) " \
      "ON CONFLICT(organization_id) DO UPDATE SET state='active', max_deployments=EXCLUDED.max_deployments, manual_override=true, verified_at=now()",
      org, L::Ledger.manual_customer(org), max_deployments
    )
  end

  # Counts calls per bucket, like the PostgreSQL limiter does within one window.
  class CountingLimiter < CP::RateLimiter
    getter counts = Hash(String, Int32).new(0)

    def allow?(bucket : String, limit : Int32, seconds : Int32 = 60) : Bool
      (@counts[bucket] += 1) <= limit
    end
  end

  def self.pkce : {String, String}
    verifier = Random::Secure.urlsafe_base64(48, padding: false)
    {verifier, Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false)}
  end
end

alias LHJ = LicenceHijackSpec

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  ENV["DATABASE_URL"] = url

  describe "Licence hijack hardening (PostgreSQL)" do
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=12")
    LHJ::CP::Migrations.run(db)
    state = LHJ::CP::PostgresControlState.new(db, ControlPlaneSpec.box)
    Spec.after_suite { db.close }

    organization = ->(name : String) do
      org = state.organizations.create("#{name}-#{UUID.random}", name)
      account = ControlPlaneSpec.account(db, "#{name}-admin")
      state.organizations.grant(org.id, account, LHJ::T::Role::Admin)
      LHJ.activate(db, org.id)
      {org.id, LHJ::L::Actor.new(org.id, account, "admin")}
    end

    it "keeps the running server's credentials until a reconnect's code is redeemed" do
      _, actor = organization.call("reconnect")
      ledger = LHJ::L::Ledger.new(db)
      origin = "https://reconnect-#{Random::Secure.hex(4)}.example"
      verifier, challenge = LHJ.pkce
      running = LHJ::L::SmartToken.parse?(ledger.redeem_enrollment(ledger.enroll(actor, origin, "Prod", challenge), verifier), nil, verify: false).not_nil!
      id = running.claims.deployment_id

      # Connect pages opened for the same address but never finished (a crafted link, an abandoned tab, a code sent
      # back to a server that is not waiting for it) leave the running server licensed.
      3.times { ledger.enroll(actor, origin, "Prod", LHJ.pkce[1]) }
      _, other_challenge = LHJ.pkce
      unredeemed = ledger.enroll(actor, origin, "Prod", other_challenge)
      expect_raises(LHJ::L::Failure, "invalid_enrollment_code") { ledger.redeem_enrollment(unredeemed, verifier) } # wrong verifier
      ledger.heartbeat(id, running.secret, origin, 1, "1").status.should eq("active")

      # Redeemed, the reconnect takes over: the old credentials stop, and the rotation is audited under the admin.
      replacement = LHJ::L::SmartToken.parse?(ledger.redeem_enrollment(ledger.enroll(actor, origin, "Prod", challenge), verifier), nil, verify: false).not_nil!
      replacement.claims.deployment_id.should eq(id)
      expect_raises(LHJ::L::Failure, "unauthorized") { ledger.heartbeat(id, running.secret, origin, 1, "1") }
      ledger.heartbeat(id, replacement.secret, origin, 1, "1").status.should eq("active")
      db.query_one("SELECT count(*) FROM control_audit WHERE actor=$1 AND action=$2", "account:#{actor.account_id}", "license.deployment.rotate_secret:#{id}", as: Int64).should eq(1)
      db.query_one("SELECT count(*) FROM licensed_enrollment_codes WHERE secret_hash=$1", Digest::SHA256.hexdigest(replacement.secret), as: Int64).should eq(0)

      # A reconnect code of a deployment disabled meanwhile is refused.
      pending = ledger.enroll(actor, origin, "Prod", challenge)
      db.exec("UPDATE licensed_deployments SET disabled_at=now() WHERE id=$1", id)
      expect_raises(LHJ::L::Failure, "invalid_enrollment_code") { ledger.redeem_enrollment(pending, verifier) }
    end

    it "does not let an admin disable another organization's deployment or end its sign-ins" do
      _, victim = organization.call("victim")
      _, intruder = organization.call("intruder")
      ledger = LHJ::L::Ledger.new(db)
      deployment, _secret, _ = ledger.register(victim, "https://victim-#{Random::Secure.hex(4)}.example", "prod")
      token = Random::Secure.hex(16)
      db.exec("INSERT INTO authly_tokens(key_hash, payload, expires_at) VALUES ($1, $2::json, now() + interval '1 hour')", token, {cid: deployment.id.to_s}.to_json)

      expect_raises(LHJ::L::Failure, "deployment_not_found") { ledger.disable(intruder, deployment.id) }
      db.query_one("SELECT revoked FROM authly_tokens WHERE key_hash=$1", token, as: Bool).should be_false
      ledger.deployment(victim, deployment.id).disabled.should be_false
      db.query_one("SELECT count(*) FROM control_audit WHERE organization_id=$1 AND action LIKE 'license.deployment.disable:%'", intruder.organization_id, as: Int64).should eq(0)

      ledger.disable(victim, deployment.id)
      db.query_one("SELECT revoked FROM authly_tokens WHERE key_hash=$1", token, as: Bool).should be_true
    end

    it "keeps a deployment the platform disabled disabled when its organization connects the address again" do
      _, actor = organization.call("platform-off")
      ledger = LHJ::L::Ledger.new(db)
      origin = "https://platform-off-#{Random::Secure.hex(4)}.example"
      deployment, _secret, _ = ledger.register(actor, origin, "prod")
      ledger.platform_set_deployment_disabled(deployment.id, true)

      expect_raises(LHJ::L::Failure, "deployment_disabled") { ledger.register(actor, origin, "prod") }
      expect_raises(LHJ::L::Failure, "deployment_disabled") { ledger.enroll(actor, origin, "prod", LHJ.pkce[1]) }
      db.query_one("SELECT disabled_at IS NOT NULL FROM licensed_deployments WHERE id=$1", deployment.id, as: Bool).should be_true

      # Disabled by the organization itself, it can still be connected again.
      ledger.platform_set_deployment_disabled(deployment.id, false)
      ledger.disable(actor, deployment.id)
      ledger.register(actor, origin, "prod")[0].id.should eq(deployment.id)
    end

    it "does not let a stranger spend a deployment's check-ins with wrong secrets" do
      _, actor = organization.call("heartbeat")
      ledger = LHJ::L::Ledger.new(db)
      deployment, secret, _ = ledger.register(actor, "https://heartbeat-#{Random::Secure.hex(4)}.example", "prod")
      app = Azu::App.new
      app.routes { endpoint LHJ::CP::LicensingHeartbeatEndpoint.new(ledger, nil, LHJ::CountingLimiter.new) }
      client = Azu::Testing::Client.new(app, [LHJ::CP::ApiBoundary.new] of HTTP::Handler)
      previous = LHJ::CP::ClientAddress.header
      LHJ::CP::ClientAddress.header = "X-Spec-Client"
      check_in = ->(from : String, with_secret : String) do
        client.post("/v1/licensing/heartbeat", headers: HTTP::Headers{
          "Authorization" => "Basic #{Base64.strict_encode("#{deployment.id}:#{with_secret}")}", "Content-Type" => "application/json", "X-Spec-Client" => from,
        }, body: {origin: "https://x.example", active_users: 1, version: "1"}.to_json).status_code
      end
      begin
        61.times { check_in.call("198.51.100.7", "0" * 64) }
        check_in.call("198.51.100.7", "0" * 64).should eq(429)
        check_in.call("192.0.2.10", secret).should eq(200)
      ensure
        LHJ::CP::ClientAddress.header = previous
        client.close
      end
    end

    it "flags instances running at the same time, not every instance a deployment ever had" do
      org, actor = organization.call("usage")
      LHJ.activate(db, org, max_deployments: 1)
      ledger = LHJ::L::Ledger.new(db)
      deployment, secret, _ = ledger.register(actor, "https://usage-#{Random::Secure.hex(4)}.example", "prod")
      # Restarts: each one is a new host:pid instance id, from the same network.
      3.times do |i|
        db.exec("INSERT INTO pro_usage_reports(organization_id, deployment_id, instance_id, source_ip, reported_at) VALUES ($1,$2,$3,$4, now() - make_interval(days => $5))",
          org, deployment.id, "old-#{i}", "10.0.0.#{i}", i + 1)
      end
      ledger.heartbeat(deployment.id, secret, "https://x.example", 1, "1", instance_id: "now-1", source_ip: "192.0.2.1")
      reports = ledger.pro_usage_reports(1000).select { |r| r.deployment_id == deployment.id }
      reports.size.should eq(4)
      reports.each(&.flags.should(be_empty))
      reports.find! { |r| r.instance_id == "now-1" }.instance_count.should eq(1)

      # A copy running elsewhere at the same time is flagged.
      ledger.heartbeat(deployment.id, secret, "https://x.example", 1, "1", instance_id: "copy-1", source_ip: "203.0.113.9")
      current = ledger.pro_usage_reports(1000).select { |r| r.deployment_id == deployment.id && r.instance_id.in?("now-1", "copy-1") }
      current.size.should eq(2)
      current.each do |report|
        report.flags.should contain("instances_exceed_servers")
        report.flags.should contain("multiple_networks")
      end
    end
  end
else
  STDERR.puts "Licence hijack specs skipped: set CONTROL_TEST_DATABASE_URL to an isolated database."
end
