require "../../src/joobqui"
require "../../src/cli"
require "../api/support"

# Erasing an account and exporting what is held about it, against the database.
# Makes the given accounts the only active admins for the block, and puts the others back.
private def alone_as_admin(*keep : JoobQUI::AccountRecord, &)
  others = JoobQUI::AccountRecord.where(role: "admin", active: true).pluck(:id, as: Int64)
  keeping = keep.map(&.id.not_nil!).to_a
  (others - keeping).each { |id| JOOBQ_DB.update.table(:accounts).set(role: "operator").where(id: id).commit }
  yield
ensure
  (others || [] of Int64).each { |id| JOOBQ_DB.update.table(:accounts).set(role: "admin").where(id: id).commit unless keeping.try(&.includes?(id)) }
end

private def server_for(governance : JoobQUI::Api::Governance, account_id : Int64?) : JoobQUI::Api::Server
  authenticator = JoobQUI::Api::SessionCookie.new(-> { ApiSpec.browser.user.try { |name| JoobQUI::Api::Principal.new(name, cookie: true, role: ApiSpec.browser.role, account_id: account_id) } })
  JoobQUI::Api::Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials, JoobQUI::Api::StaticQueues.new({"default" => 4}), ApiSpec.store,
    audit: JoobQUI::AuditStore.new, governance: governance)
end

describe JoobQUI::AccountGovernance do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    JoobQUI.migrate!
    JoobQUI::AuditEventRecord.delete_all
    JoobQUI::TokenRecord.delete_all
  end

  it "erases what ties the account to the identity provider and its second factor, and exports it before that" do
    tag = Random.rand(1_000_000)
    service = JoobQUI::AccountService.new
    ops = service.create("gov-sso-#{tag}@example.com", "govsso#{tag}", "Passw0rd!gov3", JoobQUI::Api::Role::Operator)
    id = ops.id.not_nil!
    JoobQUI::SsoAccounts.new.link(id, "https://idp.example", "subject-#{tag}")
    mfa = JoobQUI::PgMfaStore.new
    mfa.start_setup(id, "sealed-secret")
    mfa.enable(id, "sealed-secret", 5_i64, ["hash-1", "hash-2"])
    log = JoobQUI::AuditStore.new
    log.record("sso:#{ops.email}", "operator", "1.1.1.1", "account.role", ops.email, "viewer -> operator (provider groups)")
    log.record("someone-else", "operator", "1.1.1.1", "queue.pause", "default")

    exported = JoobQUI::AccountGovernance.new.export(id).not_nil!.account
    {exported.oidc_issuer, exported.oidc_subject, exported.mfa_enabled}.should eq({"https://idp.example", "subject-#{tag}", true})
    exported.to_json.should_not contain("sealed-secret")

    JoobQUI::AccountGovernance.new.erase(id)

    record = JoobQUI::AccountRecord.find!(id)
    row = {record.oidc_issuer, record.oidc_subject, record.mfa_secret, record.mfa_enabled, record.mfa_last_step}
    row.should eq({nil, nil, nil, false, nil})
    JoobQUI::MfaRecoveryCodeRecord.where(account_id: id).count.should eq(0)
    JoobQUI::AuditEventRecord.where(action: "account.role").pluck(:actor, as: String).should eq([JoobQUI::AccountGovernance.tombstone(id)])
    JoobQUI::AuditEventRecord.where(action: "queue.pause").pluck(:actor, as: String).should eq(["someone-else"])
    JoobQUI::SsoAccounts.new.by_subject("https://idp.example", "subject-#{tag}").should be_nil
  ensure
    JOOBQ_DB.delete.from(:accounts).where { (accounts.email == "gov-sso-#{tag}@example.com") | accounts.email.like("erased-%") }.commit if tag
  end

  it "erases an account: tombstone, inactive, tokens revoked, sessions ended, audit text rewritten only as designed" do
    tag = Random.rand(1_000_000)
    service = JoobQUI::AccountService.new
    boss = service.create("gov-boss-#{tag}@example.com", "govboss#{tag}", "Passw0rd!gov1", JoobQUI::Api::Role::Admin)
    ann = service.create("Gov-Ann-#{tag}@example.com", "ops", "Passw0rd!gov2", JoobQUI::Api::Role::Operator)
    ann_email = "gov-ann-#{tag}@example.com"
    begin
      alone_as_admin(boss) do
        repo = JoobQUI::TokenRepository.new
        mine = repo.create("ann-ci", JoobQUI::Api::BearerTokens.hash("t1"), JoobQUI::Api::Role::Operator, ann_email, ann.id, nil)
        other = repo.create("boss-ci", JoobQUI::Api::BearerTokens.hash("t2"), JoobQUI::Api::Role::Admin, boss.email, boss.id, nil)
        log = JoobQUI::AuditStore.new
        log.record(ann_email, "operator", "1.1.1.1", "queue.pause", "default")                   # actor is the email
        log.record("ops", "operator", "1.1.1.1", "queue.resume", "ops")                          # actor is the username; a queue called "ops"
        log.record(boss.email, "admin", "1.1.1.1", "user.role", ann_email, "operator -> viewer") # target is the email
        log.record("attempt:#{ann_email}", "", "1.1.1.1", "session.sign_in", ann_email, nil, "failure")
        log.record(boss.email, "admin", "1.1.1.1", "user.deactivate", "OPS") # username as the target of a user action
        log.record(boss.email, "admin", "1.1.1.1", "queue.pause", "ops")     # the same word, a queue: not ours

        erased = JoobQUI::AccountGovernance.new.erase(ann.id.not_nil!)

        tombstone = "erased-#{ann.id}@invalid"
        erased.tombstone.should eq(tombstone)
        erased.revoked_tokens.should eq(1)
        erased.sessions_ended.should be_true
        account = JoobQUI::AccountRecord.find(ann.id.not_nil!).not_nil!
        {account.email, account.username, account.active, account.role}.should eq({tombstone, tombstone, false, "operator"})
        account.authenticate("Passw0rd!gov2").should be_false
        ApiSpec.store.redis.exists("#{JoobQUI::SessionRevocations::USER_PREFIX}#{ann.id}").should eq(1)

        repo.get(mine.id).not_nil!.status.should eq("revoked")
        repo.get(other.id).not_nil!.status.should eq("active")
        JoobQUI::TokenRecord.where(id: mine.id).pluck(:created_by, as: String).should eq([tombstone])
        JoobQUI::TokenRecord.where(id: other.id).pluck(:created_by, as: String).should eq([boss.email])

        rows = log.search(JoobQUI::Api::AuditFilter.new, 0, 50).map { |e| {e.action, e.actor, e.target} }
        rows.should contain({"queue.pause", tombstone, "default"})
        rows.should contain({"queue.resume", tombstone, "ops"}) # the username as an actor goes; the queue named like it stays
        rows.should contain({"user.role", boss.email, tombstone})
        rows.should contain({"session.sign_in", tombstone, tombstone})
        rows.should contain({"user.deactivate", boss.email, tombstone})
        rows.should contain({"queue.pause", boss.email, "ops"})
        erased.audit_rows.should eq(6) # five rows, one of them (the failed sign-in) by both actor and target
        log.search(JoobQUI::Api::AuditFilter.new, 0, 50).none? { |e| e.actor.downcase.includes?(ann_email) || e.target.downcase.includes?(ann_email) }.should be_true
      end
    ensure
      {boss, ann}.each(&.delete!)
    end
  end

  it "refuses the last active admin, an account already erased, and one that does not exist" do
    tag = Random.rand(1_000_000)
    service = JoobQUI::AccountService.new
    root = service.create("gov-root-#{tag}@example.com", "govroot#{tag}", "Passw0rd!gov3", JoobQUI::Api::Role::Admin)
    pal = service.create("gov-pal-#{tag}@example.com", "govpal#{tag}", "Passw0rd!gov4", JoobQUI::Api::Role::Admin)
    governance = JoobQUI::AccountGovernance.new
    begin
      alone_as_admin(root, pal) do
        governance.erase(pal.id.not_nil!)
        expect_raises(JoobQUI::Api::Governance::AlreadyErased) { governance.erase(pal.id.not_nil!) }
        expect_raises(JoobQUI::Api::Directory::LastAdmin) { governance.erase(root.id.not_nil!) }
        JoobQUI::AccountRecord.find(root.id.not_nil!).not_nil!.email.should eq(root.email) # untouched
        expect_raises(JoobQUI::Api::Directory::NotFound) { governance.erase(-1_i64) }
      end
    ensure
      {root, pal}.each(&.delete!)
    end
  end

  it "erases an inactive admin even when it is the only one, and still stands if Redis cannot end the sessions" do
    tag = Random.rand(1_000_000)
    service = JoobQUI::AccountService.new
    keeper = service.create("gov-keep-#{tag}@example.com", "govkeep#{tag}", "Passw0rd!gov5", JoobQUI::Api::Role::Admin)
    gone = service.create("gov-gone-#{tag}@example.com", "govgone#{tag}", "Passw0rd!gov6", JoobQUI::Api::Role::Operator)
    saved = JoobQUI::SessionRevocations.source
    begin
      alone_as_admin(keeper) do
        JoobQUI::SessionRevocations.source = -> : ::Redis::PooledClient { raise ::Redis::Error.new("down") }
        erased = JoobQUI::AccountGovernance.new.erase(gone.id.not_nil!)
        erased.sessions_ended.should be_false
        JoobQUI::AccountRecord.find(gone.id.not_nil!).not_nil!.active.should be_false
      end
    ensure
      JoobQUI::SessionRevocations.source = saved
      {keeper, gone}.each(&.delete!)
    end
  end

  it "exports the account without its hash, and the audit events that name it" do
    tag = Random.rand(1_000_000)
    ada = JoobQUI::AccountService.new.create("gov-ada-#{tag}@example.com", "govada#{tag}", "Passw0rd!gov7", JoobQUI::Api::Role::Operator)
    governance = JoobQUI::AccountGovernance.new
    begin
      log = JoobQUI::AuditStore.new
      log.record(ada.email, "operator", "1.1.1.1", "queue.pause", "default")
      log.record("someone@example.com", "admin", "1.1.1.1", "user.role", ada.email.upcase)
      log.record("someone@example.com", "admin", "1.1.1.1", "queue.pause", "default")

      export = governance.export(ada.id.not_nil!).not_nil!
      export.account.email.should eq(ada.email)
      export.audit_events.map(&.action).should eq(["user.role", "queue.pause"])
      export.audit_events_truncated.should be_false
      json = export.to_json
      json.should_not contain("password")
      json.should_not contain(ada.password_hash)
      governance.export(-1_i64).should be_nil

      governance.erase(ada.id.not_nil!) rescue nil # the only admin, or not: either way the export keeps working
    ensure
      ada.delete!
    end
  end

  describe "on the API" do
    it "lets admins only export and erase, audits both, and will not let you erase yourself" do
      tag = Random.rand(1_000_000)
      service = JoobQUI::AccountService.new
      boss = service.create("gov-api-boss-#{tag}@example.com", "govapiboss#{tag}", "Passw0rd!gov8", JoobQUI::Api::Role::Admin)
      vic = service.create("gov-api-vic-#{tag}@example.com", "govapivic#{tag}", "Passw0rd!gov9", JoobQUI::Api::Role::Viewer)
      api = server_for(JoobQUI::AccountGovernance.new, boss.id)
      call = ->(method : String, path : String) { ApiSpec.call(method, path, nil, headers: {} of String => String, on: api) }
      begin
        alone_as_admin(boss) do
          ApiSpec.call("GET", "/api/v1/users/#{vic.id}/export", nil, headers: {} of String => String, on: api).status.should eq(401)

          ApiSpec.browser.user = "viewer@example.com"
          ApiSpec.browser.role = JoobQUI::Api::Role::Viewer
          call.call("GET", "/api/v1/users/#{vic.id}/export").status.should eq(403)
          call.call("POST", "/api/v1/users/#{vic.id}/erase").status.should eq(403)
          ApiSpec.browser.role = JoobQUI::Api::Role::Operator
          call.call("POST", "/api/v1/users/#{vic.id}/erase").status.should eq(403)

          ApiSpec.browser.user = boss.email
          ApiSpec.browser.role = JoobQUI::Api::Role::Admin
          exported = call.call("GET", "/api/v1/users/#{vic.id}/export")
          exported.status.should eq(200)
          exported["account"]["email"].as_s.should eq(vic.email)
          exported.body.should_not contain("password_hash")
          call.call("GET", "/api/v1/users/999999999/export").status.should eq(404)
          call.call("GET", "/api/v1/users/abc/export").status.should eq(404)

          call.call("POST", "/api/v1/users/#{boss.id}/erase").status.should eq(409) # yourself
          JoobQUI::AccountRecord.find(boss.id.not_nil!).not_nil!.email.should eq(boss.email)

          erased = call.call("POST", "/api/v1/users/#{vic.id}/erase")
          erased.status.should eq(200)
          erased["tombstone"].as_s.should eq("erased-#{vic.id}@invalid")
          call.call("POST", "/api/v1/users/#{vic.id}/erase").status.should eq(409) # again
          call.call("POST", "/api/v1/users/999999999/erase").status.should eq(404)

          actions = JoobQUI::AuditStore.new.search(JoobQUI::Api::AuditFilter.new, 0, 50).select(&.actor.==(boss.email)).map { |e| {e.action, e.outcome, e.target} }
          actions.should contain({"user.export", "success", "account #{vic.id}"})
          actions.should contain({"user.erase", "pending", "account #{vic.id}"})
          actions.should contain({"user.erase", "success", "account #{vic.id}"})
          actions.should contain({"user.erase", "failure", "account #{boss.id}"})
        end
      ensure
        ApiSpec.browser.user = nil
        {boss, vic}.each(&.delete!)
      end
    end
  end

  describe "the command line" do
    it "erases only with --yes, records it by account id, and refuses what the API refuses" do
      tag = Random.rand(1_000_000)
      service = JoobQUI::AccountService.new
      boss = service.create("gov-cli-boss-#{tag}@example.com", "govcliboss#{tag}", "Passw0rd!gov10", JoobQUI::Api::Role::Admin)
      pat = service.create("gov-cli-pat-#{tag}@example.com", "govclipat#{tag}", "Passw0rd!gov11", JoobQUI::Api::Role::Viewer)
      begin
        alone_as_admin(boss) do
          stdout, stderr = IO::Memory.new, IO::Memory.new
          JoobQUI::Cli.run(["accounts:erase", pat.email], stdout, stderr).should eq(1)
          stderr.to_s.should contain("--yes")
          JoobQUI::AccountRecord.find(pat.id.not_nil!).not_nil!.email.should eq(pat.email)

          JoobQUI::Cli.run(["accounts:erase", "nobody-#{tag}@example.com", "--yes"], IO::Memory.new, stderr = IO::Memory.new).should eq(1)
          stderr.to_s.should contain("No account for")

          JoobQUI::Cli.run(["accounts:erase", boss.email, "--yes"], IO::Memory.new, stderr = IO::Memory.new).should eq(1)
          stderr.to_s.should contain("last active admin")

          JoobQUI::Cli.run(["accounts:erase", pat.email, "--yes"], stdout = IO::Memory.new, IO::Memory.new).should eq(0)
          stdout.to_s.should contain("erased-#{pat.id}@invalid")
          JoobQUI::Cli.run(["accounts:erase", pat.email, "--yes"], IO::Memory.new, stderr = IO::Memory.new).should eq(1) # the address is gone now
          stderr.to_s.should contain("No account for")

          rows = JoobQUI::AuditStore.new.search(JoobQUI::Api::AuditFilter.new(action: "account.erase"), 0, 20).map { |e| {e.target, e.outcome} }
          rows.should contain({"account #{pat.id}", "pending"})
          rows.should contain({"account #{pat.id}", "success"})
          rows.should contain({"account #{boss.id}", "failure"})
          rows.map(&.[0]).none?(&.includes?(pat.email)).should be_true
        end
      ensure
        {boss, pat}.each(&.delete!)
      end
    end
  end
end
