require "./support"

# The portal's half of keeping a licence with the server it was issued to: a reconnect changes the running server's
# credentials only once the new server collected its licence, an admin cannot reach another organization's deployment,
# a deployment the platform disabled stays disabled, and the usage report flags instances running at the same time
# rather than every instance a deployment ever had.
module LicenceHijackSpec
  alias L = JoobQUI::Licensing
  alias CP = JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

  def self.activate(db, org : UUID, max_deployments : Int32 = 3)
    db.exec(
      "INSERT INTO billing_accounts(organization_id, customer_id, state, tier, max_users, max_deployments, sso_allowed, manual_override, paid_until, verified_at) " \
      "VALUES ($1,$2,'active','enterprise',0,$3,true,true,now() + interval '30 days',now()) " \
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

  # A device-code connect approved by *actor*, not yet redeemed: the device code.
  def self.approved(ledger, actor, origin : String, public_key : String? = nil) : String
    grant = ledger.device_authorize(origin, "Prod", "1", public_key, "198.51.100.1")
    ledger.device_decide(actor, grant.user_code, true)
    grant.device_code
  end

  # A device-code connect from start to licence.
  def self.connect(ledger, actor, origin : String, public_key : String? = nil) : L::SmartToken
    L::SmartToken.parse?(ledger.device_token(approved(ledger, actor, origin, public_key))[0].license_key, nil, verify: false).not_nil!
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

    it "keeps the running server's credentials until a reconnect is redeemed" do
      _, actor = organization.call("reconnect")
      ledger = LHJ::L::Ledger.new(db)
      origin = "https://reconnect-#{Random::Secure.hex(4)}.example"
      running = LHJ.connect(ledger, actor, origin)
      id = running.claims.deployment_id

      # Approved requests for the same address that are never redeemed (a phished approval, an abandoned server) leave
      # the running server licensed.
      3.times { LHJ.approved(ledger, actor, origin) }
      ledger.heartbeat(id, running.secret, origin, 1, "1").status.should eq("active")

      # Redeemed, the reconnect takes over: the old credentials stop, and the reconnect is audited under the approver.
      replacement = LHJ.connect(ledger, actor, origin)
      replacement.claims.deployment_id.should eq(id)
      expect_raises(LHJ::L::Failure, "unauthorized") { ledger.heartbeat(id, running.secret, origin, 1, "1") }
      ledger.heartbeat(id, replacement.secret, origin, 1, "1").status.should eq("active")
      db.query_one("SELECT count(*) FROM control_audit WHERE actor=$1 AND action=$2", "account:#{actor.account_id}", "license.deployment.reconnect:#{id}", as: Int64).should eq(1)

      # An approved reconnect of a deployment the platform disabled meanwhile is refused at redemption.
      pending = LHJ.approved(ledger, actor, origin)
      ledger.platform_set_deployment_disabled(id, true)
      expect_raises(LHJ::L::Failure, "deployment_disabled") { ledger.device_token(pending) }
      ledger.platform_set_deployment_disabled(id, false)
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
      expect_raises(LHJ::L::Failure, "deployment_disabled") { ledger.device_decide(actor, ledger.device_authorize(origin, "prod", "1", nil, nil).user_code, true) }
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
