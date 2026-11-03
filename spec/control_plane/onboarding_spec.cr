require "spec"
require "../../src/cli/control_plane_cli"
require "azu/testing"
require "./jobs_spec"
require "./redis_tls_spec"

module OnboardingSpec
  alias CP = JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

  class Probe < CP::EnvironmentProbe
    getter calls = 0
    property fail = false

    def call(endpoint : CP::RedisEndpoint) : CP::DurabilityReport
      @calls += 1
      raise CP::ApiFailure.new(503, "redis_probe_unavailable") if fail
      CP::DurabilityReport.new("Unverified", ["fixture_acl_restricted"])
    end
  end

  class Retire < CP::PoolRetirement
    getter revisions = [] of Int64

    def retire(environment : T::Environment) : Nil
      @revisions << environment.credential_revision
    end
  end

  class Limit < CP::RateLimiter
    property allowed = true

    def allow?(bucket : String, limit : Int32, seconds : Int32 = 60) : Bool
      allowed
    end
  end

  class ProbeConnection < CP::RedisConnection
    property closed = false
    getter commands = [] of String
    property deny_info = false
    property deny_config = false

    def command(arguments : Array(String)) : String?
      @commands << arguments.join(' ')
      raise CP::RedisCommandRefused.new if deny_info
      arguments.last == "memory" ? "maxmemory_policy:noeviction\r\nused_memory:42\r\nmaxmemory:0\r\n" : "aof_enabled:1\r\naof_last_write_status:ok\r\naof_last_bgrewrite_status:ok\r\n"
    end

    def values(arguments : Array(String)) : Array(String)?
      @commands << arguments.join(' ')
      raise CP::RedisCommandRefused.new if deny_config
      [arguments.last, arguments.last == "appendfsync" ? "always" : ""]
    end

    def close : Nil
      @closed = true
    end
  end

  class Connections < CP::ProbeConnections
    getter connection = ProbeConnection.new

    def with_connection(endpoint : CP::RedisEndpoint, &block : CP::RedisConnection -> Nil) : Nil
      yield @connection
    ensure
      @connection.close
    end
  end
end

alias OB = OnboardingSpec

describe "Secure environment onboarding" do
  it "parses the public engine Endpoint API without exposing credentials" do
    endpoint = JoobQ::RedisStore::Endpoint.parse("rediss://worker:p%40ss%3Aword@redis.example:6380/12")
    endpoint.host.should eq("redis.example")
    endpoint.password.should eq("p@ss:word")
    endpoint.database.should eq(12)
    endpoint.inspect.should_not contain("p@ss")
    endpoint.to_s.should_not contain("p@ss")
    %w[redis://u:p@redis.example rediss://:p@redis.example rediss://u:@redis.example rediss://u:p@redis.example: rediss://u:p@redis.example/-1 rediss://u:p@redis.example/1000 rediss://u:p@redis.example?verify=false rediss://u:p@redis.example/#x rediss://u:p@evil@redis.example rediss://u:p%00@redis.example rediss://u:p%zz@redis.example rediss://u:p@redis..example rediss://u:p@redis.example:65536 rediss://u:p@-redis.example].each do |url|
      ex = expect_raises(ArgumentError) { JoobQ::RedisStore::Endpoint.parse(url) }
      ex.message.to_s.should_not contain(url)
    end
  end

  it "checks every DNS answer and repeats authorization on every connection" do
    answers = [Socket::IPAddress.new("8.8.8.8", 6380)]
    calls = 0
    policy = OB::CP::DestinationPolicy.new(->(host : String, port : Int32) { calls += 1; answers })
    endpoint = OB::CP::RedisEndpoint.parse("rediss://u:p@redis.example:6380")
    policy.resolve(endpoint).address.should eq("8.8.8.8")
    answers << Socket::IPAddress.new("169.254.169.254", 6380)
    expect_raises(OB::CP::ApiFailure) { policy.resolve(endpoint) }
    answers = [Socket::IPAddress.new("::ffff:127.0.0.1", 6380)]
    expect_raises(OB::CP::ApiFailure) { policy.resolve(endpoint) }
    calls.should eq(3)
  end

  it "classifies observed durability and missing evidence conservatively" do
    aof = {"aof_enabled" => "1", "aof_last_write_status" => "ok", "aof_last_bgrewrite_status" => "ok"}
    memory = {"maxmemory_policy" => "noeviction"}
    OB::CP::DurabilityAssessment.assess(aof, memory, "always", "").level.should eq("Durable")
    %w[everysec no].each { |setting| OB::CP::DurabilityAssessment.assess(aof, memory, setting, "").level.should eq("Weak") }
    OB::CP::DurabilityAssessment.assess(aof, memory, nil, "").level.should eq("Unverified")
    OB::CP::DurabilityAssessment.assess(aof.merge({"aof_last_write_status" => "err"}), memory, "always", "").level.should eq("None")
    OB::CP::DurabilityAssessment.assess(aof, {"maxmemory_policy" => "allkeys-lru"}, "always", "").level.should eq("None")
    rdb = {"aof_enabled" => "0", "rdb_last_bgsave_status" => "ok", "rdb_last_save_time" => "123"}
    OB::CP::DurabilityAssessment.assess(rdb, memory, nil, "900 1 60 100").level.should eq("Weak")
    OB::CP::DurabilityAssessment.assess(rdb, memory, nil, "").level.should eq("None")
    OB::CP::DurabilityAssessment.assess(rdb, memory, nil, nil).level.should eq("Unverified")
    OB::CP::DurabilityAssessment.assess(rdb.merge({"rdb_last_bgsave_status" => "err"}), memory, nil, "900 1").level.should eq("None")
    OB::CP::DurabilityAssessment.assess({} of String => String, {} of String => String, nil, nil).level.should eq("Unverified")
  end

  it "uses narrow probe commands and reports denied ACL evidence as Unverified" do
    source = OB::Connections.new
    probe = OB::CP::RedisHealthProbe.new(source)
    report = probe.call(OB::CP::RedisEndpoint.parse("rediss://u:p@redis.example"))
    report.level.should eq("Durable")
    report.used_memory_bytes.should eq(42)
    source.connection.commands.should eq(["INFO persistence", "INFO memory", "CONFIG GET appendfsync", "CONFIG GET save"])
    source.connection.closed.should be_true
    source.connection.deny_config = true
    probe.call(OB::CP::RedisEndpoint.parse("rediss://u:p@redis.example")).level.should eq("Unverified")
    source.connection.deny_info = true
    probe.call(OB::CP::RedisEndpoint.parse("rediss://u:p@redis.example")).level.should eq("Unverified")
  end

  if database_url = ENV["CONTROL_TEST_DATABASE_URL"]?
    it "authorizes before probing, seals only verified credentials, and isolates rotation and reports" do
      DB.open(database_url + "?max_pool_size=4") do |db|
        OB::CP::Migrations.run(db)
        box = OB::CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
        state = OB::CP::PostgresControlState.new(db, box)
        account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES ($1,'onboarding','unused') RETURNING id", "#{UUID.random}@example.test", as: Int64)
        org = state.organizations.create("onboard-#{UUID.random}", "Onboard")
        state.organizations.grant(org.id, account, OB::T::Role::Admin)
        probe = OB::Probe.new
        pools = OB::Retire.new
        limits = OB::Limit.new
        service = OB::CP::EnvironmentOnboarding.new(state.environments, OB::CP::PostgresEnvironmentRegistration.new(db, box), OB::CP::SealedCredentialReader.new(box), probe, pools, limits, state.audit)
        auth = OB::CP::PostgresAuthenticator.new(db)
        provider = TenantJobSpec::Provider.new
        app = Azu::App.new
        OB::CP.register_api(app, OB::CP::SubmitJob.new(state.idempotency, limits, state.audit), service)
        client = Azu::Testing::Client.new(app, OB::CP.api_handlers(OB::CP::PostgresReadiness.new(db), "m" * 32, auth, state.environments, provider))
        token = auth.issue(org.id, account)
        headers = HTTP::Headers{"Authorization" => "Bearer #{token}", "Content-Type" => "application/json"}
        body = {slug: "production", name: "Production", redis_url: "rediss://acl:never-logged@redis.example"}.to_json
        begin
          client.post("/v1/environments", body: body).status_code.should eq(401)
          state.organizations.grant(org.id, account, OB::T::Role::Viewer)
          client.post("/v1/environments", headers: headers, body: body).status_code.should eq(403)
          probe.calls.should eq(0)
          state.organizations.grant(org.id, account, OB::T::Role::Admin)
          probe.fail = true
          client.post("/v1/environments", headers: headers, body: body).status_code.should eq(503)
          state.environments.list(org.id).should be_empty
          probe.fail = false
          response = client.post("/v1/environments", headers: headers, body: body)
          response.status_code.should eq(201)
          response.body.should_not contain("never-logged")
          environment = state.environments.list(org.id).first
          box.open(environment.sealed_credentials, OB::T::Scope.new(org.id, environment.id)).should eq("rediss://acl:never-logged@redis.example")
          environment.sealed_credentials.should_not contain("never-logged")
          client.post("/v1/environments", headers: headers, body: body).status_code.should eq(409)
          restricted = headers.dup
          restricted["Authorization"] = "Bearer #{auth.issue(org.id, account, environment.id)}"
          before = probe.calls
          client.post("/v1/environments/probe", headers: restricted, body: {redis_url: "rediss://acl:p@redis.example"}.to_json).status_code.should eq(403)
          client.post("/v1/environments/#{UUID.random}/probe", headers: headers, body: "{}").status_code.should eq(404)
          probe.calls.should eq(before)
          other = state.organizations.create("other-onboard-#{UUID.random}", "Other")
          state.organizations.grant(other.id, account, OB::T::Role::Admin)
          other_headers = headers.dup
          other_headers["Authorization"] = "Bearer #{auth.issue(other.id, account)}"
          client.post("/v1/environments/#{environment.id}/probe", headers: other_headers, body: "{}").status_code.should eq(404)
          probe.calls.should eq(before)
          rotate = {redis_url: "rediss://acl:new-secret@redis.example", expected_revision: 1}.to_json
          path = "/v1/environments/#{environment.id}/credentials"
          client.post(path, headers: headers, body: rotate).status_code.should eq(200)
          pools.revisions.should eq([2_i64])
          OB::CP::PostgresEnvironmentRegistration.new(db, box).observe(OB::T::Scope.new(org.id, environment.id), 1_i64, "disconnected", "{}").should be_false
          client.post(path, headers: headers, body: rotate).status_code.should eq(409)
          probe.fail = true
          client.post("/v1/environments/#{environment.id}/probe", headers: headers, body: "{}").status_code.should eq(503)
          updated = state.environments.find(OB::T::Scope.new(org.id, environment.id)).not_nil!
          updated.status.should eq("disconnected")
          updated.probe_summary.should_not contain("new-secret")
          limits.allowed = false
          client.post("/v1/environments/probe", headers: headers, body: {redis_url: "rediss://acl:p@redis.example"}.to_json).status_code.should eq(429)
          provider.acquisitions.should eq(0)
        ensure
          client.close
        end
      end
    end
  end
end

module OnboardingSpec
  class SlowConnection < CP::RedisConnection
    @closed = Channel(Nil).new(1)
    @lock = Mutex.new
    @closing = false

    def initialize(@started : Channel(Nil)); end

    def command(arguments : Array(String)) : String?
      @started.send(nil)
      @closed.receive
      raise IO::Error.new("closed")
    end

    def close : Nil
      @lock.synchronize do
        unless @closing
          @closing = true
          @closed.send(nil)
        end
      end
    end
  end

  class SlowConnections < CP::ProbeConnections
    getter started = Channel(Nil).new(8)

    def with_connection(endpoint : CP::RedisEndpoint, &block : CP::RedisConnection -> Nil) : Nil
      connection = SlowConnection.new(@started)
      yield connection
    ensure
      connection.try(&.close)
    end
  end
end

describe "Probe and pool resource boundaries" do
  it "bounds probe concurrency to eight and interrupts sockets at the overall deadline" do
    source = OB::SlowConnections.new
    metrics = OB::CP::RedisTelemetry.new
    probe = OB::CP::RedisHealthProbe.new(source, metrics, deadline: 200.milliseconds)
    endpoint = OB::CP::RedisEndpoint.parse("rediss://u:p@redis.example")
    done = Channel(String).new(8)
    started = Time.instant
    8.times do
      spawn do
        begin
          probe.call(endpoint)
          done.send("unexpected_success")
        rescue ex : OB::CP::ApiFailure
          done.send(ex.code)
        end
      end
    end
    8.times { source.started.receive }
    expect_raises(OB::CP::ApiFailure, "probe_capacity_exhausted") { probe.call(endpoint) }
    8.times { done.receive.should eq("probe_deadline_exceeded") }
    (Time.instant - started).should be < 2.seconds
    metrics.render.should contain("joobqui_redis_probe_failures_total 8")
  end

  it "shares the global connection budget between jobs and probes and evicts idle pools" do
    box = OB::CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
    connector = TLSJobSpec::DummyConnector.new
    limits = OB::CP::RedisLimits.new({"JOOBQUI_REDIS_TOTAL" => "4", "JOOBQUI_REDIS_IDLE_SECONDS" => "1"})
    provider = OB::CP::RedisStoreProvider.new(box, connector, limits)
    org, id = UUID.random, UUID.random
    scope = OB::T::Scope.new(org, id)
    url = "rediss://u:p@redis.example"
    environment = OB::T::Environment.new(id, org, "prod", "Prod", box.seal(url, scope), 1_i64, "connected", "{}")
    leases = Array.new(4) { provider.acquire(environment) }
    leases.each { |lease| expect_raises(OB::CP::ApiFailure) { lease.store.receipt(UUID.random, "a" * 64) } }
    expect_raises(OB::CP::ApiFailure, "redis_connection_budget_exhausted") { provider.with_connection(OB::CP::RedisEndpoint.parse(url)) { |_| } }
    # Retiring closes returned sockets and frees their budget for probes.
    provider.retire(environment.copy_with(credential_revision: 2_i64))
    leases.each(&.close)
    provider.with_connection(OB::CP::RedisEndpoint.parse(url)) { |_| }
    provider.telemetry.render.should contain("joobqui_redis_connections 0")
    idle = provider.acquire(environment.copy_with(credential_revision: 2_i64))
    expect_raises(OB::CP::ApiFailure) { idle.store.receipt(UUID.random, "a" * 64) }
    idle.close
    connector.connections.last.closed.should be_false
    sleep 1.05.seconds
    provider.sweep
    connector.connections.last.closed.should be_true
    provider.close
    connector.connections.all?(&.closed).should be_true
    expect_raises(ArgumentError) { OB::CP::RedisLimits.new({"JOOBQUI_POLL_CONCURRENCY" => "9"}) }
  end
end

if ENV["CONTROL_TLS_TEST"]? == "1"
  describe "Real TLS durability and onboarding" do
    context = OpenSSL::SSL::Context::Client.new
    context.ca_certificates = ENV["CONTROL_TLS_CA_FILE"]? || "/tmp/joobqui-tls/ca.crt"
    connector = OB::CP::TLSRedisConnector.new(TLSJobSpec::FixturePolicy.new, context)
    port = ENV["CONTROL_TLS_TEST_PORT"]? || "6380"
    url = "rediss://probe:fixture-pass@redis-test.example:#{port}/0"

    it "observes real persistence changes without granting configuration writes to the probe user" do
      box = OB::CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
      provider = OB::CP::RedisStoreProvider.new(box, connector)
      probe = OB::CP::RedisHealthProbe.new(OB::CP::PooledProbeConnections.new(provider), provider.telemetry)
      endpoint = OB::CP::RedisEndpoint.parse(url)
      operator = connector.connect(OB::CP::RedisEndpoint.parse("rediss://fixture-operator:fixture-pass@redis-test.example:#{port}/0"))
      begin
        operator.command(["CONFIG", "SET", "maxmemory-policy", "noeviction"])
        operator.command(["CONFIG", "SET", "save", ""])
        operator.command(["CONFIG", "SET", "appendonly", "no"])
        probe.call(endpoint).level.should eq("None")
        operator.command(["CONFIG", "SET", "maxmemory-policy", "allkeys-lru"])
        probe.call(endpoint).reasons.should contain("eviction_enabled")
        operator.command(["CONFIG", "SET", "maxmemory-policy", "noeviction"])
        operator.command(["CONFIG", "SET", "appendfsync", "always"])
        operator.command(["CONFIG", "SET", "appendonly", "yes"])
        probe.call(endpoint).level.should eq("Durable")
        operator.command(["CONFIG", "SET", "appendfsync", "everysec"])
        probe.call(endpoint).level.should eq("Weak")
        operator.command(["CONFIG", "SET", "appendonly", "no"])
        operator.command(["CONFIG", "SET", "save", "60 1"])
        operator.command(["SAVE"])
        probe.call(endpoint).level.should eq("Weak")
        restricted = OB::CP::RedisEndpoint.parse("rediss://worker:fixture-pass@redis-test.example:#{port}/0")
        probe.call(restricted).level.should eq("Unverified")
        read_only = connector.connect(endpoint)
        expect_raises(OB::CP::RedisCommandRefused) { read_only.command(["CONFIG", "SET", "appendonly", "yes"]) }
        read_only.close
        provider.telemetry.render.should contain("joobqui_redis_connections 0")
      ensure
        operator.command(["CONFIG", "SET", "appendonly", "no"])
        operator.command(["CONFIG", "SET", "save", ""])
        operator.command(["CONFIG", "SET", "maxmemory-policy", "noeviction"])
        operator.close
        provider.close
      end
    end

    if database_url = ENV["CONTROL_TEST_DATABASE_URL"]?
      it "creates and rotates through Azu after real TLS probing and persists only sealed URLs" do
        DB.open(database_url + "?max_pool_size=4") do |db|
          OB::CP::Migrations.run(db)
          box = OB::CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
          state = OB::CP::PostgresControlState.new(db, box)
          org = state.organizations.create("live-probe-#{UUID.random}", "Probe")
          account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES ($1,'probe','unused') RETURNING id", "#{UUID.random}@example.test", as: Int64)
          state.organizations.grant(org.id, account, OB::T::Role::Admin)
          auth = OB::CP::PostgresAuthenticator.new(db)
          provider = OB::CP::RedisStoreProvider.new(box, connector)
          registration = OB::CP::PostgresEnvironmentRegistration.new(db, box)
          probe = OB::CP::RedisHealthProbe.new(OB::CP::PooledProbeConnections.new(provider), provider.telemetry)
          service = OB::CP::EnvironmentOnboarding.new(state.environments, registration, OB::CP::SealedCredentialReader.new(box), probe, OB::CP::PooledRetirement.new(provider), OB::Limit.new, state.audit)
          app = Azu::App.new
          OB::CP.register_api(app, OB::CP::SubmitJob.new(state.idempotency, OB::Limit.new, state.audit), service)
          client = Azu::Testing::Client.new(app, OB::CP.api_handlers(OB::CP::PostgresReadiness.new(db), "m" * 32, auth, state.environments, provider, OB::CP::PostgresConnectionMetrics.new(db, provider.telemetry)))
          headers = HTTP::Headers{"Authorization" => "Bearer #{auth.issue(org.id, account)}", "Content-Type" => "application/json"}
          begin
            failed = client.post("/v1/environments", headers: headers, body: {slug: "bad", name: "Bad", redis_url: url.sub("fixture-pass", "wrong")}.to_json)
            failed.status_code.should eq(503)
            state.environments.list(org.id).should be_empty
            response = client.post("/v1/environments", headers: headers, body: {slug: "live", name: "Live", redis_url: url}.to_json)
            response.status_code.should eq(201)
            response.body.should_not contain("fixture-pass")
            environment = state.environments.list(org.id).first
            JSON.parse(environment.probe_summary)["level"].as_s.should eq("None")
            failed_rotation = client.post("/v1/environments/#{environment.id}/credentials", headers: headers, body: {redis_url: url.sub("fixture-pass", "wrong"), expected_revision: 1}.to_json)
            failed_rotation.status_code.should eq(503)
            unchanged = state.environments.find(OB::T::Scope.new(org.id, environment.id)).not_nil!
            unchanged.credential_revision.should eq(1)
            unchanged.sealed_credentials.should eq(environment.sealed_credentials)
            client.get("/health/ready").status_code.should eq(200)
            rotated = client.post("/v1/environments/#{environment.id}/credentials", headers: headers, body: {redis_url: url.sub("/0", "/1"), expected_revision: 1}.to_json)
            rotated.status_code.should eq(200)
            client.post("/v1/environments/#{environment.id}/probe", headers: headers, body: "{}").status_code.should eq(200)
            metrics = client.get("/metrics", headers: HTTP::Headers{"Authorization" => "Bearer #{"m" * 32}"})
            metrics.status_code.should eq(200)
            metrics.body.should contain("joobqui_redis_probe_failures_total 2")
            metrics.body.should contain("joobqui_environments{status=\"connected\"}")
            metrics.body.should_not contain("fixture-pass")
          ensure
            client.close
            provider.close
          end
        end
      end
    end
  end
end

describe "Independent environment rotation" do
  it "drains borrowed old credentials without closing another environment's connections" do
    box = OB::CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
    connector = TLSJobSpec::DummyConnector.new
    provider = OB::CP::RedisStoreProvider.new(box, connector)
    org = UUID.random
    environments = Array.new(2) do |i|
      id = UUID.random
      scope = OB::T::Scope.new(org, id)
      OB::T::Environment.new(id, org, "env-#{i}", "Env", box.seal("rediss://u:p@redis.example", scope), 1_i64, "connected", "{}")
    end
    leases = environments.map { |e| provider.acquire(e) }
    leases.each { |lease| expect_raises(OB::CP::ApiFailure) { lease.store.receipt(UUID.random, "a" * 64) } }
    provider.retire(environments.first.copy_with(credential_revision: 2_i64))
    connector.connections.none?(&.closed).should be_true
    leases.first.close
    connector.connections.first.closed.should be_true
    connector.connections.last.closed.should be_false
    expect_raises(OB::CP::ApiFailure, "environment_revision_changed") { provider.acquire(environments.first) }
    leases.last.close
    connector.connections.last.closed.should be_false
    provider.close
    connector.connections.all?(&.closed).should be_true
  end
end
