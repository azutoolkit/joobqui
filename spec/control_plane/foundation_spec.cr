require "spec"
require "../../src/cli/control_plane_cli"
require "azu/testing"
require "./support"

alias CP = JoobQUI::ControlPlane
alias Tenancy = JoobQPro::Tenancy

KEY = Base64.strict_encode(Bytes.new(32, 7_u8))

describe CP::RequestLog do
  it "prints only requests worth reading by default" do
    CP::RequestLog.level(200, 3.0, 2000.0).should eq("info")
    CP::RequestLog.level(404, 1.0, 2000.0).should eq("info")
    CP::RequestLog.level(422, 1.0, 2000.0).should eq("warn")
    CP::RequestLog.level(200, 2500.0, 2000.0).should eq("warn")
    CP::RequestLog.level(503, 1.0, 2000.0).should eq("error")
    CP::RequestLog.new({} of String => String).threshold.should eq(CP::RequestLog::LEVELS["warn"])
    CP::RequestLog.new({"JOOBQUI_REQUEST_LOG" => "INFO"}).threshold.should eq(CP::RequestLog::LEVELS["info"])
    CP::RequestLog.new({"JOOBQUI_REQUEST_LOG" => "nonsense"}).threshold.should eq(CP::RequestLog::LEVELS["warn"])
  end
end

describe CP::SecretBox do
  it "authenticates credentials, tenant binding, tampering and key rotation" do
    scope = Tenancy::Scope.new(UUID.random, UUID.random)
    box = CP::SecretBox.new("old:#{KEY}")
    sealed = box.seal("rediss://acl:password@example.com", scope)
    sealed.should_not contain("password")
    box.open(sealed, scope).should eq("rediss://acl:password@example.com")
    expect_raises(CP::SecretBox::Invalid) { box.open(sealed, Tenancy::Scope.new(UUID.random, scope.environment_id)) }
    expect_raises(CP::SecretBox::Invalid) { box.open(sealed, Tenancy::Scope.new(scope.organization_id, UUID.random)) }
    parts = sealed.split('.')
    parts[3] = Base64.strict_encode(Bytes.new(16, 0_u8))
    expect_raises(CP::SecretBox::Invalid) { box.open(parts.join('.'), scope) }
    rotated = CP::SecretBox.new("new:#{Base64.strict_encode(Bytes.new(32, 8_u8))},old:#{KEY}")
    rotated.open(sealed, scope).should contain("password")
    rotated.seal("new", scope).should start_with("v1.new.")
    expect_raises(CP::SecretBox::Invalid) { CP::SecretBox.new("short:YWJj") }
    expect_raises(CP::SecretBox::Invalid) { CP::SecretBox.new("bad:@@@@") }
    expect_raises(CP::SecretBox::Invalid) { box.open("v1.old.@@@@.@@@@.@@@@", scope) }
    expect_raises(CP::SecretBox::Invalid) { CP::SecretBox.new("old:#{KEY},old:#{KEY}") }
  end
end

describe CP::Configuration do
  it "validates secret files and cannot bypass pool bounds through the URL" do
    env = {"DATABASE_URL" => "postgres://localhost/test?max_pool_size=9999", "JOOBQUI_ENCRYPTION_KEYS" => "test:#{KEY}", "JOOBQUI_METRICS_TOKEN" => "m" * 32}
    config = CP::Configuration.new(env)
    URI.parse(config.database_url).query_params["max_pool_size"].should eq("20")
    expect_raises(ArgumentError) { CP::Configuration.new(env.merge({"JOOBQUI_DB_POOL_SIZE" => "0"})) }
    expect_raises(ArgumentError) { CP::Configuration.new(env.merge({"DATABASE_URL_FILE" => "/not/read"})) }
    expect_raises(ArgumentError) { CP::Configuration.new(env.reject("JOOBQUI_ENCRYPTION_KEYS")) }
  end

  it "keeps the static metrics token with Authly when one is set, and needs none there" do
    env = {"DATABASE_URL" => "postgres://localhost/test", "JOOBQUI_ENCRYPTION_KEYS" => "test:#{KEY}", "JOOBQUI_AUTH_MODE" => "authly"}
    CP::Configuration.new(env).metrics_token.should eq("")
    CP::Configuration.new(env.merge({"JOOBQUI_METRICS_TOKEN" => "m" * 32})).metrics_token.should eq("m" * 32)
    expect_raises(ArgumentError) { CP::Configuration.new(env.merge({"JOOBQUI_METRICS_TOKEN" => "short"})) }
    expect_raises(ArgumentError) { CP::Configuration.new(env.reject("JOOBQUI_AUTH_MODE")) }
  end
end

# This suite is intentionally explicit: never point it at a production database.
if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "PostgreSQL control plane" do
    db = DB.open(url + "?max_pool_size=12&checkout_timeout=5")
    Spec.after_suite { db.close }
    CP::Migrations.run(db)
    state = CP::PostgresControlState.new(db)

    it "migrates repeatedly and concurrently without losing existing accounts" do
      before = db.query_one("SELECT count(*) FROM accounts", as: Int64)
      done = Channel(Exception?).new
      6.times do
        spawn do
          CP::Migrations.run(db)
          done.send(nil)
        rescue ex
          done.send(ex)
        end
      end
      6.times { done.receive.should be_nil }
      db.query_one("SELECT count(*) FROM accounts", as: Int64).should eq(before)
      CP::Migrations.ready?(db).should be_true
    end

    it "scopes audit rows to an organization's environment" do
      a = state.organizations.create("a-#{UUID.random}", "A")
      env = ControlPlaneSpec.environment(db, a.id, "production")
      state.audit.append(a.id, "spec", "environment.test", "success", environment_id: env.id)
      db.query_one("SELECT count(*) FROM control_audit WHERE organization_id=$1 AND environment_id=$2", a.id, env.id, as: Int64).should eq(1)
    end

    it "deduplicates concurrent claims, replays responses and rejects conflicting bodies" do
      a = state.organizations.create("idem-#{UUID.random}", "Idempotency")
      env = ControlPlaneSpec.environment(db, a.id, "prod")
      request = Tenancy::IdempotencyRequest.new(Tenancy::Scope.new(a.id, env.id), "enqueue", "same-key", "a" * 64)
      done = Channel(Tenancy::Claim).new
      10.times { spawn { done.send(state.idempotency.claim(request)) } }
      claims = Array.new(10) { done.receive }
      claims.count(&.outcome.==("acquired")).should eq(1)
      owned = claims.find(&.outcome.==("acquired")).not_nil!
      state.idempotency.complete(request, owned, 202, %({"job_id":"stable"}))
      replay = state.idempotency.claim(request)
      replay.outcome.should eq("replay")
      replay.response_status.should eq(202)
      replay.response_body.not_nil!.should contain("stable")
      conflict = Tenancy::IdempotencyRequest.new(request.scope, "enqueue", "same-key", "b" * 64)
      expect_raises(Tenancy::Conflict) { state.idempotency.claim(conflict) }
      other = ControlPlaneSpec.environment(db, a.id, "other")
      state.idempotency.claim(Tenancy::IdempotencyRequest.new(Tenancy::Scope.new(a.id, other.id), "enqueue", "same-key", "b" * 64)).outcome.should eq("acquired")
    end

    it "fences expired leases and preserves the admission identity on recovery" do
      org = state.organizations.create("lease-#{UUID.random}", "Lease")
      env = ControlPlaneSpec.environment(db, org.id, "prod")
      req = Tenancy::IdempotencyRequest.new(Tenancy::Scope.new(org.id, env.id), "enqueue", "lease", "a" * 64)
      first = state.idempotency.claim(req)
      db.exec("UPDATE idempotency_keys SET lease_until=now()-interval '1 second' WHERE id=$1", first.id)
      second = state.idempotency.claim(req)
      second.id.should eq(first.id)
      second.lease_token.should_not eq(first.lease_token)
      expect_raises(Tenancy::LeaseLost) { state.idempotency.complete(req, first, 202, "old") }
      state.idempotency.complete(req, second, 202, "new")
      db.exec("UPDATE idempotency_keys SET expires_at=now()-interval '1 second' WHERE id=$1", second.id)
      fresh = state.idempotency.claim(req)
      fresh.id.should_not eq(second.id)
    end

    it "enforces ownership through composite foreign keys" do
      org = state.organizations.create("fk-#{UUID.random}", "FK")
      other = state.organizations.create("fk-other-#{UUID.random}", "Other")
      env = ControlPlaneSpec.environment(db, org.id, "prod")
      req = Tenancy::IdempotencyRequest.new(Tenancy::Scope.new(other.id, env.id), "enqueue", "key", "a" * 64)
      expect_raises(CQL::Postgres::ForeignKeyViolation) { state.idempotency.claim(req) }
    end

    it "shares session revocation and throttling between instances" do
      email = "#{UUID.random}@example.test"
      account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES ($1,'test','unused') RETURNING id", email, as: Int64)
      org = state.organizations.create("members-#{UUID.random}", "Members")
      state.organizations.grant(org.id, account, Tenancy::Role::Admin)
      state.organizations.membership(org.id, account).not_nil!.role.should eq(Tenancy::Role::Admin)
      state.organizations.membership(UUID.random, account).should be_nil
      first, second = CP::PostgresSessions.new(db), CP::PostgresSessions.new(db)
      token = first.issue(account)
      second.authenticate(token).should eq(account)
      first.revoke(token)
      second.authenticate(token).should be_nil
      token = first.issue(account)
      first.revoke_account(account)
      second.authenticate(token).should be_nil
      limiter = CP::PostgresRateLimits.new(db)
      key = UUID.random.to_s
      limiter.allow?(key, 1).should be_true
      CP::PostgresRateLimits.new(db).allow?(key, 1).should be_false
    end

    it "bootstraps explicit memberships without silently adding administrators" do
      slug = "bootstrap-#{UUID.random}"
      email = "#{UUID.random}@example.test"
      other_email = "#{UUID.random}@example.test"
      account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES ($1,'existing','unchanged') RETURNING id", email, as: Int64)
      db.exec("INSERT INTO accounts(email,username,password_hash) VALUES ($1,'other','unchanged')", other_email)
      CP::CLI.bootstrap(db, slug, "Bootstrap", email, "existing")
      CP::CLI.bootstrap(db, slug, "Bootstrap", email, "existing")
      org = db.query_one("SELECT id FROM organizations WHERE slug=$1", slug, as: UUID)
      state.organizations.membership(org, account).not_nil!.role.should eq(Tenancy::Role::Admin)
      expect_raises(ArgumentError) { CP::CLI.bootstrap(db, slug, "Bootstrap", other_email, "other") }
      db.query_one("SELECT password_hash FROM accounts WHERE id=$1", account, as: String).should eq("unchanged")
    end

    it "bounds retention work and removes expired control-plane data" do
      account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES ($1,'cleanup','unused') RETURNING id", "#{UUID.random}@example.test", as: Int64)
      db.exec("INSERT INTO control_sessions(token_hash,account_id,expires_at) VALUES ($1,$2,now()-interval '1 hour')", "e" * 64, account)
      db.exec("INSERT INTO control_rate_limits(bucket,starts_at,requests) VALUES ('expired-spec',now()-interval '2 days',1) ON CONFLICT (bucket) DO UPDATE SET starts_at=EXCLUDED.starts_at")
      CP::Maintenance.new(db).sweep
      db.query_one?("SELECT account_id FROM control_sessions WHERE token_hash=$1", "e" * 64, as: Int64).should be_nil
      db.query_one?("SELECT bucket FROM control_rate_limits WHERE bucket='expired-spec'", as: String).should be_nil
    end

    it "removes Pro usage reports older than 90 days in batches and keeps newer and other deployments' rows" do
      org = state.organizations.create("usage-retention-#{UUID.random}", "Usage retention").id
      deployments = [UUID.random, UUID.random]
      deployments.each do |id|
        db.exec("INSERT INTO licensed_deployments(id, organization_id, origin, secret_hash) VALUES ($1,$2,$3,$4)", id, org, "https://#{id}.example", "a" * 64)
      end
      old_count = 520 # more than one batch of 500
      db.exec("INSERT INTO pro_usage_reports(organization_id, deployment_id, instance_id, reported_at) SELECT $1::uuid, $2::uuid, 'old-' || n, now() - interval '91 days' - make_interval(secs => n) FROM generate_series(1, $3) n", org, deployments[0], old_count)
      db.exec("INSERT INTO pro_usage_reports(organization_id, deployment_id, instance_id, reported_at) SELECT $1::uuid, $2::uuid, 'old-other-' || n, now() - interval '120 days' FROM generate_series(1, 3) n", org, deployments[1])
      db.exec("INSERT INTO pro_usage_reports(organization_id, deployment_id, instance_id, reported_at) SELECT $1::uuid, $2::uuid, 'new-' || n, now() - interval '89 days' FROM generate_series(1, 4) n", org, deployments[0])
      count = ->(id : UUID, like : String) { db.query_one("SELECT count(*) FROM pro_usage_reports WHERE deployment_id=$1 AND instance_id LIKE $2", id, like, as: Int64) }

      maintenance = CP::Maintenance.new(db)
      maintenance.sweep
      # one sweep removes exactly one batch (500) of the oldest rows: the 3 rows at 120 days, then the 497 oldest of
      # deployment 0's, so 520 - 497 = 23 of deployment 0's remain
      count.call(deployments[1], "old-other-%").should eq(0)
      count.call(deployments[0], "old-%").should eq(old_count - 497)

      maintenance.sweep
      count.call(deployments[0], "old-%").should eq(0)
      count.call(deployments[1], "old-other-%").should eq(0)
      count.call(deployments[0], "new-%").should eq(4)

      maintenance.sweep # a sweep with nothing left to remove changes nothing
      count.call(deployments[0], "new-%").should eq(4)
      db.query_one("SELECT count(*) FROM pro_usage_reports WHERE organization_id=$1", org, as: Int64).should eq(4)
    end

    it "releases leadership even on an exception" do
      expect_raises(Exception, "leader failure") do
        state.leadership.with_leader(42_i64) { raise "leader failure" }
      end
      state.leadership.with_leader(42_i64) { nil }.should be_true
    end

    it "keeps liveness available when the control database is unavailable" do
      unavailable = URI.parse(url)
      unavailable.port = 1
      unavailable.query = "initial_pool_size=0&max_pool_size=2&connect_timeout=0.1&retry_attempts=0"
      closed = DB.open(unavailable.to_s)
      client = Azu::Testing::Client.new(Azu::App.new, CP.handlers(CP::PostgresReadiness.new(closed), "m" * 32))
      client.get("/health/live").status_code.should eq(200)
      client.get("/health/ready").status_code.should eq(503)
    ensure
      client.try(&.close)
      closed.try(&.close)
    end

    it "provides Azu health checks, protected metrics, and refuses legacy APIs" do
      client = Azu::Testing::Client.new(Azu::App.new, CP.handlers(CP::PostgresReadiness.new(db), "m" * 32))
      client.get("/health/live").status_code.should eq(200)
      client.get("/health/ready").status_code.should eq(200)
      client.get("/metrics").status_code.should eq(401)
      client.get("/metrics", headers: HTTP::Headers{"Authorization" => "Bearer #{"m" * 32}"}).status_code.should eq(200)
      client.get("/api/v1/jobs").status_code.should eq(404)
      client.get("/health/live").headers["X-Request-ID"]?.should_not be_nil
    ensure
      client.try(&.close)
    end
  end
else
  STDERR.puts "PostgreSQL integration specs skipped: set CONTROL_TEST_DATABASE_URL to an isolated database."
end
