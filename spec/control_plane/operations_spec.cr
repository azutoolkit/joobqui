require "./jobs_spec"
require "./redis_tls_spec"

module TenantOperationsSpec
  alias CP = JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

  record ArchiveSummary, name : String, status : String
  record ArchivedRun, run_id : String, summary : ArchiveSummary, archived_at : Int64, events : Array(String), redacted : Bool

  class Operations < CP::OperationsPort
    getter reads = 0
    getter writes = 0
    property fail = false

    def read(resource : String, offset : Int32, queue : String, state : String, id : String) : JSON::Any
      @reads += 1
      raise CP::ApiFailure.new(503, "operations_unavailable") if fail
      JSON.parse({items: [{id: resource}], total: 1, next_offset: nil, skipped: 0}.to_json)
    end

    def set_paused(resource : String, id : String, paused : Bool, actor : String) : Nil
      @writes += 1
    end

    def redrive(claim : UUID, fingerprint : String, position : Int32, revision : String, jid : String) : Nil
      @writes += 1
    end
  end

  class Engine < TenantJobSpec::Engine
    getter adapter = Operations.new

    def operations : CP::OperationsPort
      adapter
    end
  end

  class Lease < CP::StoreLease
    getter store : Engine

    def initialize(@store, @closed : Proc(Nil)); end

    def close : Nil
      @closed.call
    end
  end

  class Provider < CP::StoreProvider
    getter acquisitions = 0
    getter releases = 0
    getter engine = Engine.new

    def acquire(environment : T::Environment) : CP::StoreLease
      @acquisitions += 1
      Lease.new(engine, -> { @releases += 1; nil })
    end
  end
end

alias TO = TenantOperationsSpec

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "Tenant operations HTTP contracts" do
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=12")
    TO::CP::Migrations.run(db)
    box = TO::CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
    state = TO::CP::PostgresControlState.new(db, box)
    auth = TO::CP::PostgresAuthenticator.new(db)
    limiter = TenantJobSpec::Limit.new
    provider = TO::Provider.new
    account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES ($1,'ops-api','unused') RETURNING id", "#{UUID.random}@example.test", as: Int64)
    org = state.organizations.create("ops-#{UUID.random}", "Operations")
    other = state.organizations.create("ops-other-#{UUID.random}", "Other")
    state.organizations.grant(org.id, account, TO::T::Role::Viewer)
    env = state.environments.create(org.id, "prod", "Production", "rediss://acl:secret@redis.example")
    sibling = state.environments.create(org.id, "staging", "Staging", "rediss://acl:secret@redis.example")
    foreign = state.environments.create(other.id, "prod", "Production", "rediss://acl:secret@redis.example")
    token = auth.issue(org.id, account, env.id)
    headers = TenantJobSpec.headers(token)
    app = Azu::App.new
    TO::CP.register_operations(app, TO::CP::TenantOperations.new(limiter, state.audit, state.idempotency))
    client = Azu::Testing::Client.new(app, TO::CP.api_handlers(TO::CP::PostgresReadiness.new(db), "m" * 32, auth, state.environments, provider))
    Spec.after_suite { client.close; db.close }

    it "allows viewers to read every operations page without granting mutations" do
      TO::CP::TenantOperations::RESOURCES.each do |resource|
        response = client.get("/v1/environments/#{env.id}/#{resource}", headers: headers)
        response.status_code.should eq(200)
        JSON.parse(response.body)["items"][0]["id"].as_s.should eq(resource)
        response.headers["Cache-Control"].should eq("no-store")
      end
      before = provider.acquisitions
      %w[queues/mail/pause schedules/daily/resume dlq/job/redrive].each do |path|
        client.post("/v1/environments/#{env.id}/#{path}", headers: headers, body: "{}").status_code.should eq(403)
      end
      provider.acquisitions.should eq(before)
    end

    it "rejects organization and token environment mismatches before opening Redis" do
      before = provider.acquisitions
      [sibling, foreign].each do |inaccessible|
        TO::CP::TenantOperations::RESOURCES.each do |resource|
          client.get("/v1/environments/#{inaccessible.id}/#{resource}", headers: headers).status_code.should eq(404)
        end
      end
      provider.acquisitions.should eq(before)
    end

    it "releases resources on validation errors, Redis failures and throttling" do
      client.get("/v1/environments/#{env.id}/jobs?queue=bad%20queue", headers: headers).status_code.should eq(422)
      client.get("/v1/environments/#{env.id}/jobs?offset=100001", headers: headers).status_code.should eq(422)
      provider.engine.adapter.fail = true
      client.get("/v1/environments/#{env.id}/queues", headers: headers).status_code.should eq(503)
      provider.engine.adapter.fail = false
      limiter.enabled = false
      result = client.get("/v1/environments/#{env.id}/workers", headers: headers)
      result.status_code.should eq(429)
      result.headers["Retry-After"].should eq("60")
      limiter.enabled = true
      provider.acquisitions.should eq(provider.releases)
    end

    it "audits operator controls and replays redrive without another mutation" do
      state.organizations.grant(org.id, account, TO::T::Role::Operator)
      client.post("/v1/environments/#{env.id}/queues/mail/pause", headers: headers, body: "{}").status_code.should eq(200)
      client.post("/v1/environments/#{env.id}/queues/mail/resume", headers: headers, body: "{}").status_code.should eq(200)
      key = UUID.random.to_s
      request_headers = TenantJobSpec.headers(token, key)
      body = {position: 0, revision: "a" * 40}.to_json
      path = "/v1/environments/#{env.id}/dlq/job/redrive"
      before = provider.engine.adapter.writes
      first = client.post(path, headers: request_headers, body: body)
      first.status_code.should eq(202)
      replay = client.post(path, headers: request_headers, body: body)
      replay.status_code.should eq(202)
      replay.body.should eq(first.body)
      provider.engine.adapter.writes.should eq(before + 1)
      client.post(path, headers: request_headers, body: body.sub("a" * 40, "b" * 40)).status_code.should eq(409)
      db.query_one("SELECT count(*) FROM control_audit WHERE organization_id=$1 AND action='queues.pause:mail' AND outcome='success'", org.id, as: Int64).should eq(1)
    end
  end
end

if ENV["CONTROL_TLS_TEST"]? == "1"
  describe "Operations against real customer TLS Redis" do
    ctx = OpenSSL::SSL::Context::Client.new
    ctx.ca_certificates = ENV["CONTROL_TLS_CA_FILE"]? || "/tmp/joobqui-tls/ca.crt"
    connector = TLSJobSpec::CP::TLSRedisConnector.new(TLSJobSpec::FixturePolicy.new, ctx)
    port = ENV["CONTROL_TLS_TEST_PORT"]? || "6380"
    endpoint = TLSJobSpec::CP::RedisEndpoint.new("rediss://worker:fixture-pass@redis-test.example:#{port}/0")

    it "reads SDK queues, jobs, workers, schedules and workflow history with redaction" do
      conn = connector.connect(endpoint)
      begin
        schedules = JSON.parse(%([{"id":"daily","name":"Daily export","queue":"ops-mail","expression":"0 2 * * *","timezone":"UTC","job_type":"MailJob"}]))
        JoobQUI::OperationsPublisher.publish(conn, ["ops-mail", "ops-empty"], schedules, schedule_controls: true)
        conn.command(["RPUSH", "ops-mail", {jid: "ops-job", queue: "ops-mail", retries: 3, password: "not-for-the-browser", metadata: {api_key: "nested-secret"}}.to_json])
        worker = {id: "ops-worker", host: "worker.example", queues: ["ops-mail"], status: "running"}.to_json
        conn.command(["SET", "joobq:worker:ops-worker", worker, "EX", "30"])
        conn.command(["ZADD", "joobq:workers", Time.utc.to_unix_ms.to_s, "ops-worker"])
        conn.command(["ZADD", "joobq_pro:wf:idx:all", Time.utc.to_unix_ms.to_s, "ops-workflow"])
        conn.command(["HSET", "joobq_pro:wf:meta:ops-workflow", "status", "running", "name", "Orders", "seq", "1"])
        conn.command(["RPUSH", "joobq_pro:wf:hist:ops-workflow", %({"type":"workflow_started","data":{"token":"hidden"}})])
        adapter = TO::CP::RedisOperations.new(->(args : Array(String)) { conn.command(args) })
        jobs = adapter.read("jobs", 0, "ops-mail", "waiting", "")
        job = jobs["items"].as_a.find { |v| v["id"].as_s == "ops-job" }.not_nil!
        job["payload"]["password"].as_s.should eq("[REDACTED]")
        job["payload"]["metadata"]["api_key"].as_s.should eq("[REDACTED]")
        adapter.read("queues", 0, "", "waiting", "")["items"].as_a.any? { |v| v["name"].as_s == "ops-mail" }.should be_true
        adapter.read("workers", 0, "", "waiting", "")["items"].as_a.any? { |v| v["id"].as_s == "ops-worker" }.should be_true
        adapter.set_paused("queues", "ops-empty", true, "test")
        conn.command(["GET", "joobq:queue:ops-empty:paused"]).should eq("1")
        adapter.set_paused("queues", "ops-mail", true, "test")
        conn.command(["GET", "joobq:queue:ops-mail:paused"]).should eq("1")
        adapter.set_paused("queues", "ops-mail", false, "test")
        conn.command(["GET", "joobq:queue:ops-mail:paused"]).should be_nil
        adapter.set_paused("schedules", "daily", true, "test")
        adapter.read("schedules", 0, "", "waiting", "")["items"][0]["status"].as_s.should eq("paused")
        adapter.set_paused("schedules", "daily", false, "test")
        history = adapter.read("workflows", 0, "", "waiting", "ops-workflow")
        history["items"][0]["history"][0]["data"]["token"].as_s.should eq("[REDACTED]")
      ensure
        conn.close
      end
    end

    it "reads native build sets and schedules, and only published archive metadata" do
      conn = connector.connect(endpoint)
      begin
        conn.command(["SADD", "joobq_pro:wf:builds:known", "release-one"])
        conn.command(["HSET", "joobq_pro:wf:builds:sets", "release-one", %({"builds":["build-a","build-b"]})])
        conn.command(["ZADD", "joobq_pro:wf:builds:workers:release-one", Time.utc.to_unix_ms.to_s, "worker-a"])
        conn.command(["ZADD", "joobq_pro:wf:sched:all", "1", "nightly"])
        conn.command(["HSET", "joobq_pro:wf:sched:cfg", "nightly", %({"workflow":"Orders","cron":"0 2 * * *","timezone":"UTC","paused":false,"input":{"password":"never-return"}})])
        archived = TO::ArchivedRun.new("archived-one", TO::ArchiveSummary.new("Orders", "completed"), Time.utc.to_unix_ms, ["event-secret-not-published"], true)
        JoobQUI::OperationsPublisher.publish_archived(conn, archived)
        adapter = TO::CP::RedisOperations.new(->(args : Array(String)) { conn.command(args) })
        builds = adapter.read("workflow-builds", 0, "", "waiting", "0")
        builds["items"].as_a.find { |r| r["id"].as_s == "release-one" }.not_nil!["workers"].as_i.should eq(1)
        schedules = adapter.read("workflow-schedules", 0, "", "waiting", "")
        schedules["items"][0]["name"].as_s.should eq("Orders")
        schedules.to_json.should_not contain("never-return")
        schedules.to_json.should_not contain("input")
        archive = adapter.read("workflow-archive", 0, "", "waiting", "")
        archive["items"][0]["id"].as_s.should eq("archived-one")
        archive.to_json.should_not contain("event-secret-not-published")
        JoobQUI::OperationsPublisher.remove_archived(conn, "archived-one")
        adapter.read("workflow-archive", 0, "", "waiting", "")["items"].as_a.should be_empty
      ensure
        conn.close
      end
    end

    it "paginates and redrives one original DLQ member once, rejecting stale revisions" do
      conn = connector.connect(endpoint)
      begin
        adapter = TO::CP::RedisOperations.new(->(args : Array(String)) { conn.command(args) })
        27.times do |i|
          job = {jid: "ops-dead-#{i}", queue: "ops-redrive", max_retries: 3, retries: 0, status: "dead", error: "timeout"}.to_json
          conn.command(["ZADD", "joobq:dead_letter", (Time.utc.to_unix_ms + i).to_s, job])
        end
        page = adapter.read("dlq", 0, "", "waiting", "")
        page["items"].as_a.size.should eq(25)
        page["next_offset"].as_i.should eq(25)
        row = page["items"][0]
        claim = UUID.random
        before = conn.command(["LLEN", "ops-redrive"]).not_nil!.to_i
        2.times { adapter.redrive(claim, "a" * 64, row["position"].as_i, row["revision"].as_s, row["id"].as_s) }
        conn.command(["LLEN", "ops-redrive"]).not_nil!.to_i.should eq(before + 1)
        expect_raises(TO::CP::ApiFailure, "record_changed") { adapter.redrive(UUID.random, "b" * 64, row["position"].as_i, row["revision"].as_s, row["id"].as_s) }
        restored = JSON.parse(conn.values(["LRANGE", "ops-redrive", "-1", "-1"]).not_nil![0])
        restored["jid"].as_s.should eq(row["id"].as_s)
        restored["retries"].as_i.should eq(3)
        restored["error"].raw.should be_nil
        expect_raises(TO::CP::ApiFailure, "idempotency_conflict") { adapter.redrive(claim, "c" * 64, 0, row["revision"].as_s, row["id"].as_s) }
      ensure
        conn.close
      end
    end
  end
end

describe "Scoped operational payload limits" do
  it "preserves the operational API's 256 KiB limit while native SaaS jobs keep 64 KiB" do
    handler = TO::CP::RequestBodyLimiter.new
    body = {input: "x" * 100_000}.to_json
    env = UUID.random
    context = HTTP::Server::Context.new(HTTP::Request.new("POST", "/v1/environments/#{env}/console/api/v1/workflows", HTTP::Headers{"Content-Type" => "application/json"}, body), HTTP::Server::Response.new(IO::Memory.new))
    handler.call(context)
    context.request.body.not_nil!.gets_to_end.should eq(body)
    native = HTTP::Server::Context.new(HTTP::Request.new("POST", "/v1/environments/#{env}/jobs", HTTP::Headers{"Content-Type" => "application/json"}, body), HTTP::Server::Response.new(IO::Memory.new))
    expect_raises(TO::CP::ApiFailure, "request_too_large") { handler.call(native) }
  end
end
