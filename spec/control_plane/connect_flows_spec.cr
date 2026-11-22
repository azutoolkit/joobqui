require "./support"

# Connecting a self-hosted server by device code and by enrollment token, the installation key that signs check-ins,
# the notices mailed to org admins, the concurrent-instance signals and the rate limits around them. Every security
# property has an example that fails without it.
module ConnectFlowsSpec
  alias L = JoobQUI::Licensing
  alias CP = JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

  def self.activate(db, org : UUID, max_deployments : Int32 = 3, tier : String = "enterprise")
    db.exec(
      "INSERT INTO billing_accounts(organization_id, customer_id, state, tier, max_users, max_deployments, sso_allowed, manual_override, paid_until, verified_at) " \
      "VALUES ($1,$2,'active',$4,25,$3,true,true,now() + interval '30 days',now()) " \
      "ON CONFLICT(organization_id) DO UPDATE SET state='active', tier=EXCLUDED.tier, max_deployments=EXCLUDED.max_deployments, manual_override=true, verified_at=now()",
      org, L::Ledger.manual_customer(org), max_deployments, tier
    )
  end

  # Counts calls per bucket, like the PostgreSQL limiter does within one window.
  class CountingLimiter < CP::RateLimiter
    getter counts = Hash(String, Int32).new(0)

    def allow?(bucket : String, limit : Int32, seconds : Int32 = 60) : Bool
      (@counts[bucket] += 1) <= limit
    end
  end

  class Mailer < JoobQUI::SmtpClient
    getter sent = [] of {String, String, String}
    property failing = false

    def initialize
      super("localhost", 25, "", "", "noreply@example.test", "Test")
    end

    def deliver(to : String, subject : String, html_body : String, text_body : String? = nil) : Nil
      raise JoobQUI::SmtpClient::Error.new("refused", false) if failing
      sent << {to, subject, text_body.to_s}
    end
  end

  KEY = L::InstallationKey.public_key(L::InstallationKey.generate_seed)

  def self.origin(name : String) : String
    "https://#{name}-#{Random::Secure.hex(4)}.example"
  end

  def self.polled(db) : Nil
    db.exec("UPDATE licensed_device_requests SET last_polled_at=NULL")
  end

  # The check-in signature a server with *seed* sends for *body*.
  def self.signature(seed : Bytes, deployment : UUID, body : String = "{}", now : Time = Time.utc, path : String = "/v1/licensing/heartbeat") : L::CheckinSignature
    headers = L::InstallationKey.headers(seed, deployment.to_s, path, body, now)
    L::CheckinSignature.new(headers[L::InstallationKey::HEADER_TIMESTAMP], headers[L::InstallationKey::HEADER_NONCE], headers[L::InstallationKey::HEADER_SIGNATURE], path, body)
  end
end

alias CF = ConnectFlowsSpec

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  ENV["DATABASE_URL"] = url

  describe "Connecting self-hosted servers (PostgreSQL)" do
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=12")
    CF::CP::Migrations.run(db)
    state = CF::CP::PostgresControlState.new(db)
    Spec.after_suite { db.close }

    # An organization with a paid licence and one admin: {org id, admin actor, admin email}.
    organization = ->(name : String, max_deployments : Int32, tier : String) do
      org = state.organizations.create("#{name}-#{UUID.random}", name)
      email = "#{UUID.random}@example.test"
      account = ControlPlaneSpec.account(db, "#{name}-admin", email)
      state.organizations.grant(org.id, account, CF::T::Role::Admin)
      CF.activate(db, org.id, max_deployments, tier)
      {org.id, CF::L::Actor.new(org.id, account, "admin"), email}
    end
    paid = ->(name : String) { organization.call(name, 3, "enterprise") }

    describe "device code" do
      it "hands the licence out once, to the device code, after an admin approved the user code" do
        _, actor, _ = paid.call("once")
        ledger = CF::L::Ledger.new(db)
        grant = ledger.device_authorize(CF.origin("once"), "Prod", "1", nil, "192.0.2.1")
        expect_raises(CF::L::Failure, "authorization_pending") { ledger.device_token(grant.device_code) }
        ledger.device_decide(actor, grant.user_code, true)
        CF.polled(db)
        ledger.device_token(grant.device_code)[0].license_key.should start_with("jq_lic_")
        CF.polled(db)
        expect_raises(CF::L::Failure, "invalid_grant") { ledger.device_token(grant.device_code) }
        # Neither code is stored in the clear, and the licence is not stored at all.
        db.query_one("SELECT count(*) FROM licensed_device_requests WHERE device_hash=$1 OR user_code_hash=$2", grant.device_code, grant.user_code, as: Int64).should eq(0)
      end

      it "expires: the user code can no longer be approved and the device code answers expired_token" do
        _, actor, _ = paid.call("expiry")
        ledger = CF::L::Ledger.new(db)
        grant = ledger.device_authorize(CF.origin("expiry"), "", "1", nil, nil)
        db.exec("UPDATE licensed_device_requests SET expires_at=now() - interval '1 second' WHERE user_code_hash=$1", Digest::SHA256.hexdigest(CF::L::Ledger.user_code(grant.user_code).not_nil!))
        expect_raises(CF::L::Failure, "invalid_user_code") { ledger.device_lookup(actor, grant.user_code) }
        expect_raises(CF::L::Failure, "invalid_user_code") { ledger.device_decide(actor, grant.user_code, true) }
        expect_raises(CF::L::Failure, "expired_token") { ledger.device_token(grant.device_code) }
      end

      it "answers slow_down to a server polling faster than the interval, and makes the interval longer" do
        ledger = CF::L::Ledger.new(db)
        grant = ledger.device_authorize(CF.origin("slow"), "", "1", nil, nil)
        expect_raises(CF::L::Failure, "authorization_pending") { ledger.device_token(grant.device_code) }
        expect_raises(CF::L::Failure, "slow_down") { ledger.device_token(grant.device_code) }
        db.query_one("SELECT interval_seconds FROM licensed_device_requests WHERE device_hash=$1", Digest::SHA256.hexdigest(grant.device_code), as: Int32).should eq(10)
      end

      it "answers access_denied once an admin denied the code" do
        _, actor, _ = paid.call("deny")
        ledger = CF::L::Ledger.new(db)
        grant = ledger.device_authorize(CF.origin("deny"), "", "1", nil, nil)
        ledger.device_decide(actor, grant.user_code, false)
        expect_raises(CF::L::Failure, "access_denied") { ledger.device_token(grant.device_code) }
        # Decided once: not approvable afterwards, by anyone.
        expect_raises(CF::L::Failure, "invalid_user_code") { ledger.device_decide(actor, grant.user_code, true) }
      end

      it "binds a request to the organization that approved it: another organization cannot see, approve or deny it" do
        org_a, admin_a, _ = paid.call("org-a")
        _, admin_b, _ = paid.call("org-b")
        ledger = CF::L::Ledger.new(db)
        origin = CF.origin("bound")
        grant = ledger.device_authorize(origin, "", "1", nil, nil)
        ledger.device_decide(admin_a, grant.user_code, true)
        expect_raises(CF::L::Failure, "invalid_user_code") { ledger.device_lookup(admin_b, grant.user_code) }
        expect_raises(CF::L::Failure, "invalid_user_code") { ledger.device_decide(admin_b, grant.user_code, true) }
        expect_raises(CF::L::Failure, "invalid_user_code") { ledger.device_decide(admin_b, grant.user_code, false) }
        connection, _ = ledger.device_token(grant.device_code)
        connection.deployment.organization_id.should eq(org_a)
        db.query_one("SELECT count(*) FROM licensed_deployments WHERE origin=$1", origin, as: Int64).should eq(1)
        # Unknown, malformed and decided codes look the same.
        expect_raises(CF::L::Failure, "invalid_user_code") { ledger.device_lookup(admin_b, "BBBB-BBBB") }
        expect_raises(CF::L::Failure, "invalid_user_code") { ledger.device_lookup(admin_b, "not a code") }
      end

      it "takes no slot and rotates nothing before the server redeems, and checks the limit then" do
        org, actor, _ = organization.call("slots", 1, "pro")
        ledger = CF::L::Ledger.new(db)
        approved = Array.new(3) { |i| {i, ledger.device_authorize(CF.origin("slot-#{i}"), "", "1", nil, nil)} }
        approved.each { |_, grant| ledger.device_decide(actor, grant.user_code, true) }
        db.query_one("SELECT count(*) FROM licensed_deployments WHERE organization_id=$1", org, as: Int64).should eq(0)
        ledger.device_token(approved[0][1].device_code)
        db.query_one("SELECT count(*) FROM licensed_deployments WHERE organization_id=$1", org, as: Int64).should eq(1)
        expect_raises(CF::L::Failure, "deployment_limit_reached") { ledger.device_token(approved[1][1].device_code) }
        # The refused redemption changed nothing: the request is still approved, no deployment was added.
        db.query_one("SELECT status FROM licensed_device_requests WHERE device_hash=$1", Digest::SHA256.hexdigest(approved[1][1].device_code), as: String).should eq("approved")
        db.query_one("SELECT count(*) FROM licensed_deployments WHERE organization_id=$1", org, as: Int64).should eq(1)
      end

      it "refuses a deployment the platform disabled, at approval and at redemption" do
        _, actor, _ = paid.call("platform")
        ledger = CF::L::Ledger.new(db)
        origin = CF.origin("platform")
        grant = ledger.device_authorize(origin, "", "1", nil, nil)
        ledger.device_decide(actor, grant.user_code, true)
        deployment = ledger.device_token(grant.device_code)[0].deployment
        pending = ledger.device_authorize(origin, "", "1", nil, nil)
        ledger.device_decide(actor, pending.user_code, true)
        ledger.platform_set_deployment_disabled(deployment.id, true)
        expect_raises(CF::L::Failure, "deployment_disabled") { ledger.device_token(pending.device_code) }
        fresh = ledger.device_authorize(origin, "", "1", nil, nil)
        ledger.device_lookup(actor, fresh.user_code).disabled.should be_true
        expect_raises(CF::L::Failure, "deployment_disabled") { ledger.device_decide(actor, fresh.user_code, true) }
      end

      it "is for an org admin acting themselves: not a viewer, an environment-scoped credential or a machine client" do
        _, actor, _ = paid.call("people")
        ledger = CF::L::Ledger.new(db)
        grant = ledger.device_authorize(CF.origin("people"), "", "1", nil, nil)
        expect_raises(CF::L::Failure, "admin_required") { ledger.device_lookup(actor.copy_with(role: "operator"), grant.user_code) }
        expect_raises(CF::L::Failure, "admin_required") { ledger.device_decide(actor.copy_with(restricted: true), grant.user_code, true) }
        expect_raises(CF::L::Failure, "person_required") { ledger.device_decide(actor.copy_with(person: false), grant.user_code, true) }
        expect_raises(CF::L::Failure, "person_required") { ledger.create_enrollment_token(actor.copy_with(person: false), "", nil, 24, 1) }
      end

      it "refuses the licence when the approver is no longer an admin of the organization" do
        org, actor, _ = paid.call("demoted")
        ledger = CF::L::Ledger.new(db)
        grant = ledger.device_authorize(CF.origin("demoted"), "", "1", nil, nil)
        ledger.device_decide(actor, grant.user_code, true)
        db.exec("UPDATE organization_memberships SET role='viewer' WHERE organization_id=$1 AND account_id=$2", org, actor.account_id)
        expect_raises(CF::L::Failure, "access_denied") { ledger.device_token(grant.device_code) }
        db.query_one("SELECT count(*) FROM licensed_deployments WHERE organization_id=$1", org, as: Int64).should eq(0)
      end

      it "limits the pending requests one address may hold" do
        ledger = CF::L::Ledger.new(db)
        address = "203.0.113.#{Random.rand(1..250)}"
        db.exec("DELETE FROM licensed_device_requests WHERE client_ip=$1", address)
        CF::L::Ledger::PENDING_PER_HOST.times { ledger.device_authorize(CF.origin("flood"), "", "1", nil, address) }
        expect_raises(CF::L::Failure, "too_many_pending_requests") { ledger.device_authorize(CF.origin("flood"), "", "1", nil, address) }
      end
    end

    describe "enrollment tokens" do
      it "connects a server once, shows the token once and keeps only its hash" do
        org, actor, _ = paid.call("token")
        ledger = CF::L::Ledger.new(db)
        created, token = ledger.create_enrollment_token(actor, "fleet", nil, 24, 1)
        token.should start_with("jq_enroll_")
        created.hint.should eq(token[0, 12])
        created.hint.size.should eq(12)
        db.query_one("SELECT count(*) FROM licensed_enrollment_tokens WHERE token_hash=$1", Digest::SHA256.hexdigest(token), as: Int64).should eq(1)
        db.query_one("SELECT count(*) FROM licensed_enrollment_tokens WHERE token_hash=$1 OR hint=$1 OR name=$1", token, as: Int64).should eq(0)
        connection, name = ledger.enroll_with_token(token, CF.origin("token"), "Edge", CF::KEY, "192.0.2.5")
        connection.deployment.organization_id.should eq(org)
        name.should eq("token")
        expect_raises(CF::L::Failure, "invalid_enrollment_token") { ledger.enroll_with_token(token, CF.origin("token"), "Edge", CF::KEY, nil) }
      end

      it "allows up to max_uses connections" do
        _, actor, _ = paid.call("uses")
        ledger = CF::L::Ledger.new(db)
        _, token = ledger.create_enrollment_token(actor, "", nil, 24, 2)
        2.times { ledger.enroll_with_token(token, CF.origin("uses"), "", CF::KEY, nil) }
        expect_raises(CF::L::Failure, "invalid_enrollment_token") { ledger.enroll_with_token(token, CF.origin("uses"), "", CF::KEY, nil) }
        expect_raises(CF::L::Failure, "invalid_enrollment_token_request") { ledger.create_enrollment_token(actor, "", nil, 24, 11) }
        expect_raises(CF::L::Failure, "invalid_enrollment_token_request") { ledger.create_enrollment_token(actor, "", nil, 169, 1) }
      end

      it "refuses an expired or revoked token, and another organization cannot revoke it" do
        _, actor, _ = paid.call("revoked")
        _, intruder, _ = paid.call("intruder")
        ledger = CF::L::Ledger.new(db)
        created, token = ledger.create_enrollment_token(actor, "", nil, 1, 3)
        expect_raises(CF::L::Failure, "enrollment_token_not_found") { ledger.revoke_enrollment_token(intruder, created.id) }
        ledger.revoke_enrollment_token(actor, created.id)
        expect_raises(CF::L::Failure, "invalid_enrollment_token") { ledger.enroll_with_token(token, CF.origin("revoked"), "", CF::KEY, nil) }
        ledger.enrollment_tokens(actor).find! { |t| t.id == created.id }.active?.should be_false
        ledger.enrollment_tokens(intruder).none? { |t| t.id == created.id }.should be_true

        _, stale = ledger.create_enrollment_token(actor, "", nil, 1, 1)
        db.exec("UPDATE licensed_enrollment_tokens SET expires_at=now() - interval '1 second' WHERE token_hash=$1", Digest::SHA256.hexdigest(stale))
        expect_raises(CF::L::Failure, "invalid_enrollment_token") { ledger.enroll_with_token(stale, CF.origin("revoked"), "", CF::KEY, nil) }
      end

      it "connects only the address it allows, and a refused connection spends no use" do
        _, actor, _ = paid.call("allowed")
        ledger = CF::L::Ledger.new(db)
        origin = CF.origin("allowed")
        _, token = ledger.create_enrollment_token(actor, "", origin + "/", 24, 1)
        expect_raises(CF::L::Failure, "invalid_enrollment_token") { ledger.enroll_with_token(token, CF.origin("elsewhere"), "", CF::KEY, nil) }
        ledger.enroll_with_token(token, origin, "", CF::KEY, nil)[0].deployment.origin.should eq(origin)
      end

      it "does not spend a use when the platform disabled the deployment at that address" do
        _, actor, _ = paid.call("token-platform")
        ledger = CF::L::Ledger.new(db)
        origin = CF.origin("token-platform")
        deployment, _, _ = ledger.register(actor, origin, "prod")
        ledger.platform_set_deployment_disabled(deployment.id, true)
        _, token = ledger.create_enrollment_token(actor, "", nil, 24, 1)
        expect_raises(CF::L::Failure, "deployment_disabled") { ledger.enroll_with_token(token, origin, "", CF::KEY, nil) }
        db.query_one("SELECT uses FROM licensed_enrollment_tokens WHERE token_hash=$1", Digest::SHA256.hexdigest(token), as: Int32).should eq(0)
        ledger.enroll_with_token(token, CF.origin("token-platform"), "", CF::KEY, nil)
      end

      it "needs a paid licence to make one" do
        org = state.organizations.create("unpaid-#{UUID.random}", "Unpaid")
        account = ControlPlaneSpec.account(db, "unpaid-admin")
        state.organizations.grant(org.id, account, CF::T::Role::Admin)
        expect_raises(CF::L::Failure, "paid_license_required") { CF::L::Ledger.new(db).create_enrollment_token(CF::L::Actor.new(org.id, account, "admin"), "", nil, 24, 1) }
      end
    end

    describe "installation key" do
      it "requires signed check-ins once a key is registered, and refuses a replayed or unsigned one" do
        _, actor, _ = paid.call("signed")
        ledger = CF::L::Ledger.new(db)
        seed = CF::L::InstallationKey.generate_seed
        origin = CF.origin("signed")
        grant = ledger.device_authorize(origin, "", "1", CF::L::InstallationKey.public_key(seed), nil)
        ledger.device_decide(actor, grant.user_code, true)
        licence = CF::L::SmartToken.parse?(ledger.device_token(grant.device_code)[0].license_key, nil, verify: false).not_nil!
        id = licence.claims.deployment_id

        # The secret alone (leaked from a log, Redis or an environment dump) no longer checks in.
        expect_raises(CF::L::Failure, "signature_required") { ledger.heartbeat(id, licence.secret, origin, 1, "1") }
        signed = CF.signature(seed, id)
        ledger.heartbeat(id, licence.secret, origin, 1, "1", signature: signed).status.should eq("active")
        expect_raises(CF::L::Failure, "signature_replayed") { ledger.heartbeat(id, licence.secret, origin, 1, "1", signature: signed) }
        expect_raises(CF::L::Failure, "signature_invalid") { ledger.heartbeat(id, licence.secret, origin, 1, "1", signature: CF.signature(CF::L::InstallationKey.generate_seed, id)) }
        expect_raises(CF::L::Failure, "signature_invalid") { ledger.heartbeat(id, licence.secret, origin, 1, "1", signature: CF.signature(seed, id, path: "/v1/licensing/self/disable")) }
        expect_raises(CF::L::Failure, "signature_clock_skew") { ledger.heartbeat(id, licence.secret, origin, 1, "1", signature: CF.signature(seed, id, now: Time.utc - 10.minutes)) }
        # A signature does not replace the secret.
        expect_raises(CF::L::Failure, "unauthorized") { ledger.heartbeat(id, "0" * 64, origin, 1, "1", signature: CF.signature(seed, id)) }
        # Self-disable is a check-in too.
        expect_raises(CF::L::Failure, "signature_required") { ledger.self_disable(id, licence.secret) }
        ledger.self_disable(id, licence.secret, CF.signature(seed, id, path: "/v1/licensing/self/disable"))
      end

      it "keeps Basic check-ins of a server connected without a key (an older version) working" do
        _, actor, _ = paid.call("legacy")
        ledger = CF::L::Ledger.new(db)
        deployment, secret, _ = ledger.register(actor, CF.origin("legacy"), "prod")
        ledger.heartbeat(deployment.id, secret, deployment.origin, 1, "1").status.should eq("active")
      end

      it "refuses a malformed key" do
        expect_raises(CF::L::Failure, "invalid_installation_key") { CF::L::Ledger.new(db).device_authorize(CF.origin("badkey"), "", "1", "bm90IGEga2V5", nil) }
      end
    end

    describe "notices and instance signals" do
      it "mails the admins once when a renewal payment fails and once when the licence stops being active" do
        org = state.organizations.create("dunning-#{UUID.random}", "Dunning")
        email = "#{UUID.random}@example.test"
        state.organizations.grant(org.id, ControlPlaneSpec.account(db, "dunning", email), CF::T::Role::Admin)
        mailer = CF::Mailer.new
        ledger = CF::L::Ledger.new(db)
        ledger.notices = CF::L::LicenceNotices.new(db, mailer, "https://portal.example", async: false)
        customer = "cus_#{UUID.random.to_s.delete('-')}"
        sub = "sub_#{UUID.random.to_s.delete('-')}"
        ledger.attach_customer(org.id, customer)
        subjects = -> { mailer.sent.map(&.[1]) }

        ledger.update(CF::L::Subscription.new(customer, sub, "active", Time.utc + 30.days, true, "pro"))
        subjects.call.should be_empty # paying: nothing to say

        # The renewal failed a day ago: the grace starts, and the admins hear about it once, with the date it ends.
        since = Time.utc - 1.day
        2.times { ledger.update(CF::L::Subscription.new(customer, sub, "past_due", since + 30.days, false, "pro", since)) }
        subjects.call.should eq(["The payment for your JoobQ licence failed"])
        mailer.sent.last[0].should eq(email)
        mailer.sent.last[2].should contain("Licence active until: #{(since + 7.days).to_s("%Y-%m-%d")}")

        # Paid after all: no mail, and a later failure is a new event.
        ledger.update(CF::L::Subscription.new(customer, sub, "active", Time.utc + 30.days, true, "pro"))
        subjects.call.size.should eq(1)

        # Cancelled (or refunded, or the grace ran out): the licence is no longer active, said once.
        2.times { ledger.update(CF::L::Subscription.new(customer, sub, "canceled", Time.utc - 1.minute, false, "pro")) }
        subjects.call.should eq(["The payment for your JoobQ licence failed", "Your JoobQ licence is no longer active"])
        mailer.sent.last[2].should contain("Open licensing and billing: https://portal.example/ui/licensing")

        # A mail that cannot be sent never fails the billing update.
        mailer.failing = true
        ledger.update(CF::L::Subscription.new(customer, sub, "active", Time.utc + 30.days, true, "pro"))
        ledger.update(CF::L::Subscription.new(customer, sub, "canceled", Time.utc - 1.minute, false, "pro"))
        db.query_one("SELECT state FROM billing_accounts WHERE organization_id=$1", org.id, as: String).should eq("unverified")
      end

      it "mails every org admin when a server connects, reconnects, enrolls or a token is made, and a mail failure fails nothing" do
        org, actor, email = paid.call("notices")
        second = "#{UUID.random}@example.test"
        state.organizations.grant(org, ControlPlaneSpec.account(db, "second-admin", second), CF::T::Role::Admin)
        viewer = "#{UUID.random}@example.test"
        state.organizations.grant(org, ControlPlaneSpec.account(db, "viewer", viewer), CF::T::Role::Viewer)
        mailer = CF::Mailer.new
        ledger = CF::L::Ledger.new(db)
        ledger.notices = CF::L::LicenceNotices.new(db, mailer, "https://portal.example", async: false)
        origin = CF.origin("notices")
        grant = ledger.device_authorize(origin, "Prod east", "1", nil, "198.51.100.23")
        ledger.device_decide(actor, grant.user_code, true)
        ledger.device_token(grant.device_code)
        mailer.sent.map(&.[0]).sort.should eq([email, second].sort)
        mailer.sent.first[1].should eq("A self-hosted server was connected to your JoobQ licence")
        text = mailer.sent.first[2]
        {"Prod east", origin, "198.51.100.23", email, "https://portal.example/ui/licensing", "Not you?"}.each { |fact| text.should contain(fact) }
        text.should_not contain(grant.device_code)

        mailer.sent.clear
        again = ledger.device_authorize(origin, "Prod east", "1", nil, nil)
        ledger.device_decide(actor, again.user_code, true)
        ledger.device_token(again.device_code)
        mailer.sent.first[1].should contain("reconnected")

        mailer.sent.clear
        _, token = ledger.create_enrollment_token(actor, "fleet", nil, 24, 1)
        mailer.sent.first[1].should contain("enrollment token was created")
        mailer.sent.none? { |sent| sent[2].includes?(token) }.should be_true
        mailer.sent.clear
        ledger.enroll_with_token(token, CF.origin("notices"), "", CF::KEY, nil)
        mailer.sent.first[1].should contain("enrollment token")
        mailer.sent.none? { |sent| sent[2].includes?(token) }.should be_true

        mailer.failing = true
        failing = ledger.device_authorize(CF.origin("notices"), "", "1", nil, nil)
        ledger.device_decide(actor, failing.user_code, true)
        ledger.device_token(failing.device_code)[0].license_key.should start_with("jq_lic_")
      end

      it "flags instances above the tier's limit and mails the org and platform admins at most once a day" do
        org, actor, email = organization.call("instances", 1, "pro")
        platform_email = "#{UUID.random}@example.test"
        db.exec("UPDATE accounts SET platform_admin=true WHERE id=$1", ControlPlaneSpec.account(db, "platform", platform_email))
        mailer = CF::Mailer.new
        ledger = CF::L::Ledger.new(db)
        ledger.notices = CF::L::LicenceNotices.new(db, mailer, "https://portal.example", async: false)
        deployment, secret, _ = ledger.register(actor, CF.origin("instances"), "prod")
        mailer.sent.clear
        # Pro allows two instances at the same time (replicas, blue/green): no signal.
        2.times { |i| ledger.heartbeat(deployment.id, secret, deployment.origin, 1, "1", instance_id: "replica-#{i}", source_ip: "192.0.2.1") }
        mailer.sent.should be_empty
        ledger.deployments(org).find! { |d| d.id == deployment.id }.anomaly_flags.should be_empty
        # A third installation is flagged from the second check-in in a row that sees it, and still checks in.
        ledger.heartbeat(deployment.id, secret, deployment.origin, 1, "1", instance_id: "copy", source_ip: "192.0.2.1").status.should eq("active")
        ledger.deployments(org).find! { |d| d.id == deployment.id }.anomaly_flags.should be_empty
        mailer.sent.should be_empty
        ledger.heartbeat(deployment.id, secret, deployment.origin, 1, "1", instance_id: "copy", source_ip: "192.0.2.1").status.should eq("active")
        ledger.deployments(org).find! { |d| d.id == deployment.id }.anomaly_flags.should eq(["instance_limit_exceeded"])
        recipients = mailer.sent.map(&.[0])
        recipients.should contain(email)
        recipients.should contain(platform_email)
        mailer.sent.first[1].should contain("More instances")
        # Throttled: once per deployment per day.
        mailer.sent.clear
        3.times { ledger.heartbeat(deployment.id, secret, deployment.origin, 1, "1", instance_id: "copy", source_ip: "203.0.113.4") }
        mailer.sent.should be_empty
        ledger.deployments(org).find! { |d| d.id == deployment.id }.anomaly_flags.should eq(["instance_limit_exceeded", "multiple_networks"])
        db.exec("UPDATE licensed_deployments SET anomaly_notified_at=now() - interval '25 hours' WHERE id=$1", deployment.id)
        ledger.heartbeat(deployment.id, secret, deployment.origin, 1, "1", instance_id: "copy", source_ip: "203.0.113.4")
        mailer.sent.map(&.[0]).should contain(email)
        # The platform override lifts the limit; more than one network alone is shown but never mailed.
        ledger.platform_set_instance_limit(org, 0)
        db.exec("UPDATE licensed_deployments SET anomaly_flags=NULL, anomaly_seen_at=NULL, anomaly_notified_at=NULL WHERE id=$1", deployment.id)
        mailer.sent.clear
        ledger.heartbeat(deployment.id, secret, deployment.origin, 1, "1", instance_id: "copy", source_ip: "192.0.2.1")
        ledger.deployments(org).find! { |d| d.id == deployment.id }.anomaly_flags.should eq(["multiple_networks"])
        mailer.sent.should be_empty
      end

      it "counts one network for an installation seen over IPv4 and IPv6, or through one NAT pool" do
        CF::L::Ledger.networks(["192.0.2.10", "192.0.2.77", "2001:db8:1::5", "2001:db8:1:9::1"]).should eq(1)
        CF::L::Ledger.networks(["192.0.2.10", "198.51.100.1"]).should eq(2)
        CF::L::Ledger.networks([] of String).should eq(0)
      end

      it "withholds the Pro key from an instance above the limit, unless the platform turns enforcement off" do
        org, actor, _ = organization.call("enforce", 1, "pro")
        seed = Random::Secure.random_bytes(32)
        issuer = CF::L::ProIssuer.new(CF::L::ProSigningKey::Key.new(seed, "spec"))
        ledger = CF::L::Ledger.new(db, pro_issuer: issuer)
        deployment, secret, _ = ledger.register(actor, CF.origin("enforce"), "prod")
        ledger.enforce_instance_limit = true
        2.times { |i| ledger.heartbeat(deployment.id, secret, deployment.origin, 1, "1", instance_id: "i-#{i}").pro_license_key.should_not be_nil }
        # A third installation's first check-in (a restart, a blue/green switch) keeps Pro: enforcement, like the signal,
        # needs the limit exceeded on two check-ins in a row.
        ledger.heartbeat(deployment.id, secret, deployment.origin, 1, "1", instance_id: "i-2").pro_license_key.should_not be_nil
        third = ledger.heartbeat(deployment.id, secret, deployment.origin, 1, "1", instance_id: "i-2")
        third.status.should eq("active")
        third.pro_license_key.should be_nil
        # Installations already running keep theirs.
        ledger.heartbeat(deployment.id, secret, deployment.origin, 1, "1", instance_id: "i-0").pro_license_key.should_not be_nil
        # Turned off, nothing is withheld.
        ledger.enforce_instance_limit = false
        ledger.heartbeat(deployment.id, secret, deployment.origin, 1, "1", instance_id: "i-2").pro_license_key.should_not be_nil
        CF::L::Ledger.new(db, env: {"JOOBQUI_INSTANCE_LIMIT_ENFORCE" => "true"}).enforce_instance_limit.should be_true
        CF::L::Ledger.new(db, env: {} of String => String).enforce_instance_limit.should be_true # the default: a licence is not shared
        CF::L::Ledger.new(db, env: {"JOOBQUI_INSTANCE_LIMIT_ENFORCE" => "false"}).enforce_instance_limit.should be_false
        org.should_not be_nil
      end
    end

    describe "what a plan change and arrears do to connected servers" do
      it "stops renewing the newest servers once the licence has fewer slots, and gives a Pro key in arrears no second grace" do
        org, actor, _ = organization.call("shrink", 2, "enterprise")
        seed = Random::Secure.random_bytes(32)
        issuer = CF::L::ProIssuer.new(CF::L::ProSigningKey::Key.new(seed, "spec"))
        ledger = CF::L::Ledger.new(db, pro_issuer: issuer)
        first, first_secret, _ = ledger.register(actor, CF.origin("shrink-a"), "a")
        second, second_secret, _ = ledger.register(actor, CF.origin("shrink-b"), "b")
        ledger.heartbeat(second.id, second_secret, second.origin, 1, "1").status.should eq("active")

        # A downgrade leaves one slot: the oldest server keeps it, the newer one is no longer renewed.
        db.exec("UPDATE billing_accounts SET max_deployments=1 WHERE organization_id=$1", org)
        ledger.heartbeat(first.id, first_secret, first.origin, 1, "1").status.should eq("active")
        expect_raises(CF::L::Failure, "deployment_limit_exceeded") { ledger.heartbeat(second.id, second_secret, second.origin, 1, "1") }
        # Disabling the older one frees its slot.
        db.exec("UPDATE licensed_deployments SET disabled_at=now() WHERE id=$1", first.id)
        ledger.heartbeat(second.id, second_secret, second.origin, 1, "1").status.should eq("active")

        # A paid period: the Pro key may outlive it by the grace days. In arrears paid_until already is the end of the
        # grace, and the key ends with it.
        keys = {"spec" => CF::L::Ed25519.public_key_for(seed)}
        ends = Time.utc + 2.days
        db.exec("UPDATE billing_accounts SET paid_until=$2, in_arrears=false WHERE organization_id=$1", org, ends)
        paid_key = CF::L::ProToken.verify?(ledger.heartbeat(second.id, second_secret, second.origin, 1, "1").pro_license_key, keys).not_nil!
        paid_key.expires_at.should be > ends + 1.day
        db.exec("UPDATE billing_accounts SET in_arrears=true WHERE organization_id=$1", org)
        grace_key = CF::L::ProToken.verify?(ledger.heartbeat(second.id, second_secret, second.origin, 1, "1").pro_license_key, keys).not_nil!
        grace_key.expires_at.should be <= ends + 1.second
      end

      it "leaves connecting and re-keying servers, and the trial, to people" do
        _, actor, _ = paid.call("machines")
        ledger = CF::L::Ledger.new(db)
        machine = actor.copy_with(person: false)
        expect_raises(CF::L::Failure, "person_required") { ledger.register(machine, CF.origin("machines"), "prod") }
        deployment, _, _ = ledger.register(actor, CF.origin("machines"), "prod")
        expect_raises(CF::L::Failure, "person_required") { ledger.rotate_secret(machine, deployment.id) }
        ledger.rotate_secret(actor, deployment.id)[0].id.should eq(deployment.id)
      end
    end

    describe "redemption long after the admin acted" do
      it "redeems an enrollment token and collects an approved code with billing evidence older than 90 seconds" do
        org, actor, _ = paid.call("late")
        ledger = CF::L::Ledger.new(db)
        _, token = ledger.create_enrollment_token(actor, "", nil, 24, 2)
        grant = ledger.device_authorize(CF.origin("late"), "", "1", nil, nil)
        ledger.device_decide(actor, grant.user_code, true)
        # Stripe-billed (no manual override), evidence read 5 minutes ago: not "eligible" for an admin action now.
        db.exec("UPDATE billing_accounts SET manual_override=false, verified_at=now() - interval '5 minutes' WHERE organization_id=$1", org)
        ledger.eligible?(org).should be_false
        ledger.enroll_with_token(token, CF.origin("late"), "", CF::KEY, nil)[0].license_key.should start_with("jq_lic_")
        ledger.device_token(grant.device_code)[0].license_key.should start_with("jq_lic_")
        # Not paid (a financial hold): still refused, and the token keeps its use.
        db.exec("UPDATE billing_accounts SET financial_hold=true WHERE organization_id=$1", org)
        expect_raises(CF::L::Failure, "paid_license_required") { ledger.enroll_with_token(token, CF.origin("late"), "", CF::KEY, nil) }
        db.query_one("SELECT uses FROM licensed_enrollment_tokens WHERE token_hash=$1", Digest::SHA256.hexdigest(token), as: Int32).should eq(1)
      end

      it "records the poll even when the redemption fails, so polling faster still gets slow_down" do
        _, actor, _ = organization.call("poll-fail", 1, "pro")
        ledger = CF::L::Ledger.new(db)
        first = ledger.device_authorize(CF.origin("poll-fail"), "", "1", nil, nil)
        second = ledger.device_authorize(CF.origin("poll-fail"), "", "1", nil, nil)
        [first, second].each { |grant| ledger.device_decide(actor, grant.user_code, true) }
        ledger.device_token(first.device_code)
        expect_raises(CF::L::Failure, "deployment_limit_reached") { ledger.device_token(second.device_code) }
        expect_raises(CF::L::Failure, "slow_down") { ledger.device_token(second.device_code) }
      end
    end

    describe "keys and reconnects" do
      it "requires an installation key to enroll with a token" do
        _, actor, _ = paid.call("token-key")
        ledger = CF::L::Ledger.new(db)
        _, token = ledger.create_enrollment_token(actor, "", nil, 24, 1)
        expect_raises(CF::L::Failure, "invalid_installation_key") { ledger.enroll_with_token(token, CF.origin("token-key"), "", nil, nil) }
        db.query_one("SELECT uses FROM licensed_enrollment_tokens WHERE token_hash=$1", Digest::SHA256.hexdigest(token), as: Int32).should eq(0)
      end

      it "lets a token for any address create servers but not take over a running one; one made for the address may" do
        _, actor, _ = paid.call("takeover")
        ledger = CF::L::Ledger.new(db)
        origin = CF.origin("takeover")
        _, any = ledger.create_enrollment_token(actor, "", nil, 24, 2)
        ledger.enroll_with_token(any, origin, "", CF::KEY, nil)
        expect_raises(CF::L::Failure, "deployment_already_connected") { ledger.enroll_with_token(any, origin, "", CF::KEY, nil) }
        _, pinned = ledger.create_enrollment_token(actor, "", origin, 24, 1)
        ledger.enroll_with_token(pinned, origin, "", CF::KEY, nil)[1].should eq("takeover")
      end

      it "never moves a server with an installation key back to the secret alone" do
        _, actor, _ = paid.call("downgrade")
        ledger = CF::L::Ledger.new(db)
        origin = CF.origin("downgrade")
        keyed = ledger.device_authorize(origin, "", "1", CF::KEY, nil)
        ledger.device_decide(actor, keyed.user_code, true)
        ledger.device_token(keyed.device_code)
        keyless = ledger.device_authorize(origin, "", "1", nil, nil)
        ledger.device_decide(actor, keyless.user_code, true)
        expect_raises(CF::L::Failure, "installation_key_required") { ledger.device_token(keyless.device_code) }
        db.query_one("SELECT installation_key IS NOT NULL FROM licensed_deployments WHERE origin=$1", origin, as: Bool).should be_true
      end

      it "refuses a reconnect that brings another installation key and leaves the running server's credentials" do
        _, actor, _ = paid.call("keyswap")
        ledger = CF::L::Ledger.new(db)
        origin = CF.origin("keyswap")
        first = ledger.device_authorize(origin, "", "1", CF::KEY, nil)
        ledger.device_decide(actor, first.user_code, true)
        ledger.device_token(first.device_code)
        stored = -> { db.query_one("SELECT secret_hash, installation_key FROM licensed_deployments WHERE origin=$1", origin, as: {String, String}) }
        before = stored.call

        other = ledger.device_authorize(origin, "", "1", CF::L::InstallationKey.public_key(CF::L::InstallationKey.generate_seed), nil)
        ledger.device_decide(actor, other.user_code, true)
        expect_raises(CF::L::Failure, "installation_key_mismatch") { ledger.device_token(other.device_code) }
        stored.call.should eq(before)
        expect_raises(CF::L::Failure, "access_denied") { ledger.device_token(other.device_code) } # not redeemable later, e.g. after the admin disables the old server

        same = ledger.device_authorize(origin, "", "1", CF::KEY, nil)
        ledger.device_decide(actor, same.user_code, true)
        ledger.device_token(same.device_code)
        stored.call[1].should eq(before[1])
        stored.call[0].should_not eq(before[0]) # the same key reconnects as before, with a fresh secret
      end

      it "does not let a reconnect give a keyless running server a key either" do
        _, actor, _ = paid.call("keyless-swap")
        ledger = CF::L::Ledger.new(db)
        origin = CF.origin("keyless-swap")
        legacy = ledger.device_authorize(origin, "", "1", nil, nil)
        ledger.device_decide(actor, legacy.user_code, true)
        ledger.device_token(legacy.device_code)
        before = db.query_one("SELECT secret_hash FROM licensed_deployments WHERE origin=$1", origin, as: String)

        keyed = ledger.device_authorize(origin, "", "1", CF::KEY, nil)
        ledger.device_decide(actor, keyed.user_code, true)
        expect_raises(CF::L::Failure, "installation_key_mismatch") { ledger.device_token(keyed.device_code) }
        db.query_one("SELECT secret_hash, installation_key IS NULL FROM licensed_deployments WHERE origin=$1", origin, as: {String, Bool}).should eq({before, true})
      end

      it "caps pending requests per address only when the address is really the caller's" do
        ledger = CF::L::Ledger.new(db)
        db.exec("DELETE FROM licensed_device_requests WHERE client_ip IN ('unknown', '203.0.113.200')")
        (CF::L::Ledger::PENDING_PER_HOST + 2).times { ledger.device_authorize(CF.origin("proxy"), "", "1", nil, "203.0.113.200", trusted_ip: false) }
        # The untrusted address is not shown to the approving admin, and one source cannot fill one server's requests
        # for ever: at most a few pending per server address, and requests nobody polls expire after two minutes.
        db.query_one("SELECT count(*) FROM licensed_device_requests WHERE client_ip='203.0.113.200'", as: Int64).should eq(0)
        origin = CF.origin("one-origin")
        CF::L::Ledger::PENDING_PER_ORIGIN.times { ledger.device_authorize(origin, "", "1", nil, "203.0.113.200", trusted_ip: false) }
        expect_raises(CF::L::Failure, "too_many_pending_requests") { ledger.device_authorize(origin, "", "1", nil, "203.0.113.200", trusted_ip: false) }
        db.exec("UPDATE licensed_device_requests SET created_at=now() - interval '3 minutes' WHERE origin=$1", origin)
        ledger.device_authorize(origin, "", "1", nil, "203.0.113.200", trusted_ip: false).user_code.size.should eq(9)
      end
    end

    describe "over HTTP" do
      ledger = CF::L::Ledger.new(db)
      limiter = CF::CountingLimiter.new
      auth = CF::CP::PostgresAuthenticator.new(db)
      app = Azu::App.new
      app.routes do
        endpoint CF::CP::LicensingDeviceAuthorizeEndpoint.new(ledger, limiter)
        endpoint CF::CP::LicensingDeviceTokenEndpoint.new(ledger, nil, limiter)
        endpoint CF::CP::LicensingDeviceReadEndpoint.new(ledger, nil, limiter)
        endpoint CF::CP::LicensingDeviceApproveEndpoint.new(ledger, nil, limiter)
        endpoint CF::CP::LicensingEnrollmentTokenCreateEndpoint.new(ledger, nil, limiter)
        endpoint CF::CP::LicensingEnrollmentTokensEndpoint.new(ledger, nil, limiter)
        endpoint CF::CP::LicensingTokenEnrollEndpoint.new(ledger, nil, limiter)
      end
      client = Azu::Testing::Client.new(app, CF::CP.api_handlers(CF::CP::PostgresReadiness.new(db), "m" * 32, auth))
      json = HTTP::Headers{"Content-Type" => "application/json"}
      Spec.after_suite { client.close }

      it "answers RFC 8628 errors in the portal's envelope, and the code and link to the portal's connect page" do
        org, actor, _ = paid.call("http")
        response = client.post("/v1/licensing/device/authorize", headers: json, body: {origin: CF.origin("http"), name: "Prod", software_version: "1"}.to_json)
        response.status_code.should eq(200)
        body = JSON.parse(response.body)
        response.headers["Cache-Control"].should contain("no-store")
        body["verification_uri"].as_s.should end_with("/ui/connect")
        body["verification_uri_complete"].as_s.should end_with("/ui/connect?user_code=#{URI.encode_www_form(body["user_code"].as_s)}")
        body["expires_in"].should eq(600)
        poll = client.post("/v1/licensing/device/token", headers: json, body: {device_code: body["device_code"]}.to_json)
        poll.status_code.should eq(400)
        JSON.parse(poll.body)["error"]["code"].should eq("authorization_pending")

        headers = ControlPlaneSpec.headers(auth.issue(org, actor.account_id))
        client.post("/v1/licensing/device/lookup", headers: headers, body: {user_code: body["user_code"]}.to_json).status_code.should eq(200)
        client.post("/v1/licensing/device/approve", headers: headers, body: {user_code: body["user_code"]}.to_json).status_code.should eq(200)
        CF.polled(db)
        done = client.post("/v1/licensing/device/token", headers: json, body: {device_code: body["device_code"]}.to_json)
        done.status_code.should eq(200)
        JSON.parse(done.body)["license_key"].as_s.should start_with("jq_lic_")
      end

      it "does not let an environment-scoped credential approve a code or make a token" do
        org, actor, _ = paid.call("http-scoped")
        environment = ControlPlaneSpec.environment(db, org, "connect-#{Random::Secure.hex(3)}")
        scoped = ControlPlaneSpec.headers(auth.issue(org, actor.account_id, environment.id))
        grant = ledger.device_authorize(CF.origin("scoped"), "", "1", nil, nil)
        client.post("/v1/licensing/device/approve", headers: scoped, body: {user_code: grant.user_code}.to_json).status_code.should eq(403)
        client.post("/v1/licensing/enrollment-tokens", headers: scoped, body: "{}").status_code.should eq(403)
        db.query_one("SELECT status FROM licensed_device_requests WHERE device_hash=$1", Digest::SHA256.hexdigest(grant.device_code), as: String).should eq("pending")
      end

      it "throttles connect requests, enrollments and user-code guesses" do
        org, actor, _ = paid.call("http-throttle")
        db.exec("DELETE FROM licensed_device_requests WHERE client_ip='198.51.100.77'")
        previous = CF::CP::ClientAddress.header
        CF::CP::ClientAddress.header = "X-Spec-Client"
        begin
          from = json.dup.tap { |h| h["X-Spec-Client"] = "198.51.100.77" }
          10.times { client.post("/v1/licensing/device/authorize", headers: from, body: {origin: CF.origin("t")}.to_json).status_code.should eq(200) }
          client.post("/v1/licensing/device/authorize", headers: from, body: {origin: CF.origin("t")}.to_json).status_code.should eq(429)
          10.times { client.post("/v1/licensing/enroll", headers: from, body: {token: "jq_enroll_#{"x" * 43}", origin: CF.origin("t"), public_key: CF::KEY}.to_json).status_code.should eq(401) }
          client.post("/v1/licensing/enroll", headers: from, body: {token: "jq_enroll_#{"x" * 43}", origin: CF.origin("t"), public_key: CF::KEY}.to_json).status_code.should eq(429)
          # Only failures are charged: a valid token from the same address still connects.
          _, valid = ledger.create_enrollment_token(actor, "", nil, 24, 1)
          client.post("/v1/licensing/enroll", headers: from, body: {token: valid, origin: CF.origin("t"), public_key: CF::KEY}.to_json).status_code.should eq(200)
          headers = ControlPlaneSpec.headers(auth.issue(org, actor.account_id))
          10.times { client.post("/v1/licensing/device/lookup", headers: headers, body: {user_code: "BBBB-CCCC"}.to_json).status_code.should eq(404) }
          client.post("/v1/licensing/device/lookup", headers: headers, body: {user_code: "BBBB-CCCC"}.to_json).status_code.should eq(429)
        ensure
          CF::CP::ClientAddress.header = previous
        end
      end

      it "does not let garbage from one untrusted address lock out everyone behind it" do
        org, actor, _ = paid.call("http-untrusted")
        previous = CF::CP::ClientAddress.header
        CF::CP::ClientAddress.header = nil
        begin
          15.times { client.post("/v1/licensing/enroll", headers: json, body: {token: "jq_enroll_#{"y" * 43}", origin: CF.origin("u"), public_key: CF::KEY}.to_json).status_code.should eq(401) }
          130.times { client.post("/v1/licensing/device/token", headers: json, body: {device_code: "z" * 43}.to_json).status_code.should eq(400) }
          _, valid = ledger.create_enrollment_token(actor, "", nil, 24, 1)
          client.post("/v1/licensing/enroll", headers: json, body: {token: valid, origin: CF.origin("u"), public_key: CF::KEY}.to_json).status_code.should eq(200)
          # The approving admin is not shown a proxy's address as the requester's.
          body = JSON.parse(client.post("/v1/licensing/device/authorize", headers: json, body: {origin: CF.origin("u")}.to_json).body)
          headers = ControlPlaneSpec.headers(auth.issue(org, actor.account_id))
          looked = client.post("/v1/licensing/device/lookup", headers: headers, body: {user_code: body["user_code"]}.to_json)
          JSON.parse(looked.body)["client_ip"]?.try(&.raw).should be_nil
        ensure
          CF::CP::ClientAddress.header = previous
        end
      end

      it "shows a new token once and lists it without it" do
        org, actor, _ = paid.call("http-token")
        headers = ControlPlaneSpec.headers(auth.issue(org, actor.account_id))
        created = client.post("/v1/licensing/enrollment-tokens", headers: headers, body: {name: "fleet", max_uses: 3, expires_in_hours: 48}.to_json)
        created.status_code.should eq(201)
        token = JSON.parse(created.body)["token"].as_s
        token.should start_with("jq_enroll_")
        listed = client.get("/v1/licensing/enrollment-tokens", headers: headers)
        listed.body.should_not contain(token)
        JSON.parse(listed.body)["tokens"][0]["max_uses"].should eq(3)
      end
    end

    it "limits the OAuth back channel per authenticated client, and failed authentication per address" do
      limiter = CF::CountingLimiter.new
      request = HTTP::Request.new("POST", "/oauth/token")
      context = HTTP::Server::Context.new(request, HTTP::Server::Response.new(IO::Memory.new))
      # Failures from one address (a flood, or everyone behind one proxy) never spend a deployment's own bucket.
      60.times { CF::CP.oauth_allowed?(limiter, context, "token", nil).should be_true }
      CF::CP.oauth_allowed?(limiter, context, "token", nil).should be_false
      300.times { CF::CP.oauth_allowed?(limiter, context, "token", "deployment-a").should be_true }
      CF::CP.oauth_allowed?(limiter, context, "token", "deployment-a").should be_false
      CF::CP.oauth_allowed?(limiter, context, "token", "deployment-b").should be_true
      CF::CP.oauth_allowed?(limiter, context, "introspect", "deployment-a").should be_true
    end
  end
else
  STDERR.puts "Connect flow specs skipped: set CONTROL_TEST_DATABASE_URL to an isolated database."
end

describe "Portal start-up warnings" do
  it "warns in production when the client address header is not set" do
    JoobQUI::ControlPlane::CLI.client_ip_warning({"CRYSTAL_ENV" => "production"}).not_nil!.should contain("JOOBQUI_CLIENT_IP_HEADER")
    JoobQUI::ControlPlane::CLI.client_ip_warning({"CRYSTAL_ENV" => "production", "JOOBQUI_CLIENT_IP_HEADER" => "Fly-Client-IP"}).should be_nil
    JoobQUI::ControlPlane::CLI.client_ip_warning({"CRYSTAL_ENV" => "development"}).should be_nil
  end
end
