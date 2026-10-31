require "../../src/joobqui"
require "../../src/cli"
require "../api/support"

# The database-backed audit log, token store and account directory.
def run_sql(sql : String, *args) : Nil
  JOOBQ_DB.exec_query { |db| db.exec(sql, args: args.to_a.map(&.as(DB::Any))) }
end

describe "access, in the database" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    JoobQUI.migrate!
    JOOBQ_DB.exec("DELETE FROM audit_events")
    JOOBQ_DB.exec("DELETE FROM tokens")
  end

  describe JoobQUI::AuditStore do
    it "stores events and lists them newest first, filtered, with a stray % meaning itself" do
      log = JoobQUI::AuditStore.new
      now = Time.utc.to_unix_ms
      log.record("ann@example.com", "operator", "1.1.1.1", "queue.pause", "default", "a detail", "success", "r1")
      log.write(JoobQUI::Api::AuditEvent.new(0_i64, now - 10 * 86_400_000, "old@example.com", "viewer", "x", "old", "", nil, "failure", "r0"))
      log.record("bob@example.com", "viewer", "2.2.2.2", "session.sign_in", "bob", nil, "failure", "r2")

      all = log.search(JoobQUI::Api::AuditFilter.new, 0, 10)
      all.map(&.request_id).should eq(%w[r2 r0 r1])
      all.last.detail.should eq("a detail")
      all.first.detail.should be_nil
      log.search(JoobQUI::Api::AuditFilter.new(actor: "ANN"), 0, 10).map(&.request_id).should eq(%w[r1])
      log.search(JoobQUI::Api::AuditFilter.new(action: "sign_in", outcome: "failure"), 0, 10).map(&.request_id).should eq(%w[r2])
      log.search(JoobQUI::Api::AuditFilter.new(from: now - 1000), 0, 10).map(&.request_id).should eq(%w[r2 r1])
      log.search(JoobQUI::Api::AuditFilter.new(to: now - 86_400_000), 0, 10).map(&.request_id).should eq(%w[r0])
      log.search(JoobQUI::Api::AuditFilter.new(action: "%"), 0, 10).should be_empty
      log.search(JoobQUI::Api::AuditFilter.new, 1, 1).map(&.request_id).should eq(%w[r0])
    end

    it "cuts what is longer than its column instead of losing the event" do
      log = JoobQUI::AuditStore.new
      log.record("a" * 400, "admin", "c", "x" * 300, "t" * 900, "d" * 400, "success", "r" * 100)

      event = log.search(JoobQUI::Api::AuditFilter.new, 0, 1).first
      {event.actor.size, event.action.size, event.target.size, event.detail.not_nil!.size, event.request_id.size}.should eq({255, 100, 500, 255, 64})
    end

    it "removes events older than the cut-off, and only those" do
      log = JoobQUI::AuditStore.new
      log.write(JoobQUI::Api::AuditEvent.new(0_i64, (Time.utc - 400.days).to_unix_ms, "a", "", "x", "old", "", nil, "success", "r0"))
      log.record("b", "", "x", "new")

      log.purge(Time.utc - 365.days).should eq(1)
      log.search(JoobQUI::Api::AuditFilter.new, 0, 10).map(&.action).should eq(["new"])
    end

    it "does not raise when the table is gone, so a request does not fail" do
      log = JoobQUI::AuditStore.new
      JOOBQ_DB.exec("ALTER TABLE audit_events RENAME TO audit_events_away")
      begin
        log.record("a", "", "x", "lost.event")
      ensure
        JOOBQ_DB.exec("ALTER TABLE audit_events_away RENAME TO audit_events")
      end
    end

    it "reads the retention from the environment: 365 days unless given a whole number of days" do
      JoobQUI::AuditStore.retention(nil).should eq(365.days)
      JoobQUI::AuditStore.retention(" 30 ").should eq(30.days)
      JoobQUI::AuditStore.retention("0").should eq(365.days)
      JoobQUI::AuditStore.retention("a year").should eq(365.days)
    end
  end

  describe JoobQUI::TokenRepository do
    it "keeps a hash, finds only active tokens, notes use once a minute, and revokes" do
      repo = JoobQUI::TokenRepository.new
      hash = JoobQUI::Api::BearerTokens.hash("jq_secret")
      token = repo.create("ci", hash, JoobQUI::Api::Role::Operator, "admin@example.com", nil, Time.utc + 1.day)
      token.status.should eq("active")
      token.last_used_at.should be_nil
      JOOBQ_DB.exec_query { |db| db.scalar("SELECT COUNT(*) FROM tokens WHERE token_hash = $1", hash).as(Int64) }.should eq(1)

      repo.find_active("nope").should be_nil
      first = repo.find_active(hash).not_nil!.token
      first.role.should eq("operator")
      used = repo.list(0, 10).first.last_used_at.not_nil!
      repo.find_active(hash)
      repo.list(0, 10).first.last_used_at.should eq(used) # not written again within the minute

      JOOBQ_DB.exec("UPDATE tokens SET last_used_at = last_used_at - interval '2 minutes'")
      repo.find_active(hash)
      repo.list(0, 10).first.last_used_at.not_nil!.should be > (used - 100)

      repo.revoke(token.id).not_nil!.status.should eq("revoked")
      repo.find_active(hash).should be_nil
      repo.revoke(999_i64).should be_nil
    end

    it "does not find an expired token" do
      repo = JoobQUI::TokenRepository.new
      hash = JoobQUI::Api::BearerTokens.hash("jq_old")
      token = repo.create("old", hash, JoobQUI::Api::Role::Viewer, "admin", nil, Time.utc + 1.hour)
      run_sql("UPDATE tokens SET expires_at = now() at time zone 'utc' - interval '1 minute' WHERE id = $1", token.id)

      repo.find_active(hash).should be_nil
      repo.list(0, 10).first.status.should eq("expired")
    end
  end

  describe JoobQUI::AccountDirectory do
    it "changes roles and activity, ends sessions, and keeps one active admin" do
      directory = JoobQUI::AccountDirectory.new
      service = JoobQUI::AccountService.new
      tag = Random.rand(1_000_000)
      other_admins = JOOBQ_DB.exec_query do |db|
        ids = [] of Int64
        db.query_each("SELECT id FROM accounts WHERE role = 'admin' AND active") { |rs| ids << rs.read(Int64) }
        ids
      end
      other_admins.each { |id| run_sql("UPDATE accounts SET role = 'operator' WHERE id = $1", id) }
      root = service.create("dir-root-#{tag}@example.com", "dirroot#{tag}", "Passw0rd!dir1", JoobQUI::Api::Role::Admin)
      vera = service.create("dir-vera-#{tag}@example.com", "dirvera#{tag}", "Passw0rd!dir2")

      begin
        directory.list(0, 100).map(&.email).should contain("dir-vera-#{tag}@example.com")
        directory.find(vera.id.not_nil!).not_nil!.role.should eq("viewer")
        directory.find(-1_i64).should be_nil

        expect_raises(JoobQUI::Api::Directory::LastAdmin) { directory.change_role(root.id.not_nil!, JoobQUI::Api::Role::Viewer) }
        expect_raises(JoobQUI::Api::Directory::LastAdmin) { directory.set_active(root.id.not_nil!, false) }
        directory.find(root.id.not_nil!).not_nil!.role.should eq("admin")

        key = "#{JoobQUI::SessionRevocations::USER_PREFIX}#{vera.id}"
        ApiSpec.store.redis.exists(key).should eq(0)
        directory.set_active(vera.id.not_nil!, false).member.active.should be_false
        ApiSpec.store.redis.exists(key).should eq(1) # deactivating ended its sessions
        ApiSpec.store.redis.del(key)
        directory.set_active(vera.id.not_nil!, true).member.active.should be_true
        ApiSpec.store.redis.exists(key).should eq(0)
        directory.change_role(vera.id.not_nil!, JoobQUI::Api::Role::Admin).member.role.should eq("admin")
        ApiSpec.store.redis.exists(key).should eq(1)

        directory.change_role(root.id.not_nil!, JoobQUI::Api::Role::Viewer).member.role.should eq("viewer") # vera is an admin now
      ensure
        {root, vera}.each(&.delete!)
        other_admins.each { |id| run_sql("UPDATE accounts SET role = 'admin' WHERE id = $1", id) }
      end
    end
  end

  describe "demoting an account" do
    it "revokes the tokens it made in the same change, leaves others alone, and still changes the role if Redis cannot end the sessions" do
      directory = JoobQUI::AccountDirectory.new
      repo = JoobQUI::TokenRepository.new
      service = JoobQUI::AccountService.new
      tag = Random.rand(1_000_000)
      admins = JOOBQ_DB.exec_query do |db|
        ids = [] of Int64
        db.query_each("SELECT id FROM accounts WHERE role = 'admin' AND active") { |rs| ids << rs.read(Int64) }
        ids
      end
      admins.each { |id| run_sql("UPDATE accounts SET role = 'operator' WHERE id = $1", id) }
      boss = service.create("tok-boss-#{tag}@example.com", "tokboss#{tag}", "Passw0rd!tok1", JoobQUI::Api::Role::Admin)
      olga = service.create("tok-olga-#{tag}@example.com", "tokolga#{tag}", "Passw0rd!tok2", JoobQUI::Api::Role::Operator)
      begin
        hash = ->(text : String) { JoobQUI::Api::BearerTokens.hash(text) }
        theirs = repo.create("olga-ci", hash.call("a"), JoobQUI::Api::Role::Operator, olga.email, olga.id, nil)
        also = repo.create("olga-two", hash.call("b"), JoobQUI::Api::Role::Viewer, olga.email, olga.id, Time.utc + 1.day)
        mine = repo.create("boss-ci", hash.call("c"), JoobQUI::Api::Role::Admin, boss.email, boss.id, nil)
        expect_raises(JoobQUI::Api::TokenStore::NameTaken) { repo.create("OLGA-CI", hash.call("d"), JoobQUI::Api::Role::Viewer, "x", nil, nil) }

        # promoting revokes nothing
        directory.change_role(olga.id.not_nil!, JoobQUI::Api::Role::Admin).revoked_tokens.should eq(0)
        repo.get(theirs.id).not_nil!.status.should eq("active")

        # Redis down: the change stands, and says the sessions were not ended
        saved = JoobQUI::SessionRevocations.source
        JoobQUI::SessionRevocations.source = -> : ::Redis::PooledClient { raise ::Redis::Error.new("down") }
        begin
          changed = directory.change_role(olga.id.not_nil!, JoobQUI::Api::Role::Viewer)
          changed.sessions_ended.should be_false
          changed.revoked_tokens.should eq(2)
          changed.member.role.should eq("viewer")
        ensure
          JoobQUI::SessionRevocations.source = saved
        end

        repo.get(theirs.id).not_nil!.status.should eq("revoked")
        repo.get(also.id).not_nil!.status.should eq("revoked")
        repo.get(mine.id).not_nil!.status.should eq("active")
        repo.find_active(hash.call("a")).should be_nil

        directory.set_active(olga.id.not_nil!, false).member.active.should be_false
        expect_raises(JoobQUI::Api::Directory::NotFound) { directory.change_role(-1_i64, JoobQUI::Api::Role::Viewer) }
      ensure
        {boss, olga}.each(&.delete!)
        admins.each { |id| run_sql("UPDATE accounts SET role = 'admin' WHERE id = $1", id) }
      end
    end
  end

  describe "the tokens migration" do
    it "renames later tokens whose names clash ignoring case, guesses the creating account, and can run twice" do
      tag = Random.rand(1_000_000)
      tokens, accounts = "tok_mig_#{tag}", "acc_mig_#{tag}"
      run_sql("CREATE TABLE #{accounts} (id BIGSERIAL PRIMARY KEY, email TEXT, username TEXT)")
      run_sql("CREATE TABLE #{tokens} (id BIGSERIAL PRIMARY KEY, name VARCHAR(100) NOT NULL, created_by VARCHAR(255) NOT NULL)")
      begin
        run_sql("INSERT INTO #{accounts} (email, username) VALUES ('ann@example.com', 'ann'), ('bob@example.com', 'bobby')")
        run_sql("INSERT INTO #{tokens} (name, created_by) VALUES ('Deploy', 'ann@example.com'), ('deploy', 'bobby'), ('DEPLOY', 'token:abcd1234'), ('other', 'Ann@Example.com')")

        2.times { JoobQUI::Migrations.tokens_creator_and_unique_names(tokens, accounts).each { |sql| run_sql(sql) } }

        rows = JOOBQ_DB.exec_query do |db|
          found = [] of {String, Int64?}
          db.query_each("SELECT name, created_by_account_id FROM #{tokens} ORDER BY id") { |rs| found << {rs.read(String), rs.read(Int64?)} }
          found
        end
        rows.map(&.[0]).should eq(["Deploy", "deploy #2", "DEPLOY #3", "other"])
        rows.map { |_, owner| owner.nil? }.should eq([false, false, true, false])
        rows[0][1].should eq(rows[3][1]) # ann, by email in either case
        expect_raises(Exception) { run_sql("INSERT INTO #{tokens} (name, created_by) VALUES ('OTHER', 'x')") }
      ensure
        run_sql("DROP TABLE #{tokens}")
        run_sql("DROP TABLE #{accounts}")
      end
    end
  end

  describe JoobQUI::AccountStanding do
    it "turns a cookie down once the account is deactivated or has another role, and forgets at once what this process changes" do
      service = JoobQUI::AccountService.new
      tag = Random.rand(1_000_000)
      account = service.create("stand-#{tag}@example.com", "stand#{tag}", "Passw0rd!sta1", JoobQUI::Api::Role::Operator)
      id = account.id.not_nil!
      begin
        JoobQUI::AccountStanding.current?(id, "operator").should be_true
        JoobQUI::AccountStanding.current?(id, "admin").should be_false

        run_sql("UPDATE accounts SET role = 'viewer' WHERE id = $1", id) # changed behind this process's back: the cache still says operator
        JoobQUI::AccountStanding.current?(id, "operator").should be_true

        service.update(id, {:active => "false"}) # changed through the service: forgotten at once
        JoobQUI::AccountStanding.current?(id, "viewer").should be_false
        JoobQUI::AccountStanding.current?(nil, "viewer").should be_true
      ensure
        account.delete!
      end
    end
  end

  describe "the command line" do
    it "records its tasks as the actor cli, and never an invite code or a password" do
      tag = Random.rand(1_000_000)
      ENV["JOOBQUI_ACCOUNT_PASSWORD"] = "Passw0rd!cli9"
      stdout, stderr = IO::Memory.new, IO::Memory.new
      email = "audit-#{tag}@example.com"

      begin
        JoobQUI::Cli.run(["accounts:create", email, "audit#{tag}", "--role", "operator"], stdout, stderr).should eq(0)
        JoobQUI::Cli.run(["accounts:role", email, "viewer"], stdout, stderr).should eq(0)
        JoobQUI::Cli.run(["invites:create", "3"], stdout, stderr).should eq(0)
      ensure
        ENV.delete("JOOBQUI_ACCOUNT_PASSWORD")
        JoobQUI::AccountRecord.find_by(email: email).try(&.delete!)
      end

      # The same name the command line gives itself: CI containers have no USER.
      user = ENV["USER"]?.presence || ENV["LOGNAME"]?.presence || "unknown"
      events = JoobQUI::AuditStore.new.search(JoobQUI::Api::AuditFilter.new, 0, 10).reverse
      events.map { |e| {e.actor, e.action, e.target, e.detail} }.should eq([
        {"cli:#{user}", "account.create", email, "operator"},
        {"cli:#{user}", "account.role", email, "operator -> viewer"},
        {"cli:#{user}", "account.role", email, "operator -> viewer"},
        {"cli:#{user}", "invite.create", "viewer", "valid 3 days"},
      ])
      code = stdout.to_s.lines.last.strip
      events.to_json.should_not contain(code)
      events.to_json.should_not contain("Passw0rd!cli9")
    end
  end
end
