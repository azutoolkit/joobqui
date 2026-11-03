require "spec"
require "../../src/services/control_plane/api"
require "azu/testing"
require "joobq"

module TLSJobSpec
  alias CP = JoobQUI::ControlPlane

  class MailJob
    include JoobQ::Job
    property message : String

    def initialize(@message = "hello"); end

    def perform; end
  end

  # Test-only adapter to route a public hostname to an isolated private fixture.
  # Production policy has no private-network switch or environment override.
  class FixturePolicy < CP::DestinationPolicy
    def resolve(endpoint : CP::RedisEndpoint) : Socket::IPAddress
      Socket::Addrinfo.tcp(ENV["CONTROL_TLS_TEST_HOST"]? || "joobqui-redis-tls", endpoint.port, timeout: 2.seconds).first.ip_address
    end
  end

  class DummyConnection < CP::RedisConnection
    property closed = false

    def command(arguments : Array(String)) : String?
      "OK"
    end

    def close : Nil
      @closed = true
    end
  end

  class DummyConnector < CP::RedisConnector
    getter connections = [] of DummyConnection

    def connect(endpoint : CP::RedisEndpoint) : CP::RedisConnection
      DummyConnection.new.tap { |c| @connections << c }
    end
  end
end

describe "Bounded Redis pools" do
  it "times out at four connections and closes idle and borrowed connections on retirement" do
    global = Channel(Nil).new(128)
    128.times { global.send(nil) }
    connector = TLSJobSpec::DummyConnector.new
    pool = TLSJobSpec::CP::RedisPool.new(TLSJobSpec::CP::RedisEndpoint.new("rediss://acl:pass@redis.example"), connector, global)
    connections = Array.new(4) { pool.checkout }
    expect_raises(TLSJobSpec::CP::ApiFailure) { pool.checkout }
    pool.release(connections.pop)
    pool.close
    connections.each { |c| pool.release(c) }
    connector.connections.all?(&.closed).should be_true
    expect_raises(TLSJobSpec::CP::ApiFailure) { pool.checkout }
    128.times { global.receive }
  end

  it "enforces the global budget across environment pools and returns capacity after closing" do
    global = Channel(Nil).new(128)
    128.times { global.send(nil) }
    connector = TLSJobSpec::DummyConnector.new
    endpoint = TLSJobSpec::CP::RedisEndpoint.new("rediss://acl:pass@redis.example")
    pools = Array.new(33) { TLSJobSpec::CP::RedisPool.new(endpoint, connector, global) }
    borrowed = pools.first(32).map { |pool| Array.new(4) { pool.checkout } }
    expect_raises(TLSJobSpec::CP::ApiFailure) { pools.last.checkout }
    borrowed.each_with_index { |items, i| items.each { |c| pools[i].release(c) }; pools[i].close }
    final = pools.last.checkout
    pools.last.release(final)
    pools.last.close
    connector.connections.all?(&.closed).should be_true
    128.times { global.receive }
  end

  it "reuses pools within a revision and retires old credential pools without cross-tenant reuse" do
    box = TLSJobSpec::CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
    connector = TLSJobSpec::DummyConnector.new
    provider = TLSJobSpec::CP::RedisStoreProvider.new(box, connector)
    org, id = UUID.random, UUID.random
    scope = JoobQPro::Tenancy::Scope.new(org, id)
    sealed = box.seal("rediss://acl:pass@redis.example", scope)
    env = JoobQPro::Tenancy::Environment.new(id, org, "prod", "Prod", sealed, 1_i64, "pending", "{}")
    lease = provider.acquire(env)
    # GET of an unknown marker returns an invalid reply from the dummy, but
    # still exercises the checkout and lease return boundary.
    expect_raises(TLSJobSpec::CP::ApiFailure) { lease.store.receipt(UUID.random, "a" * 64) }
    lease.close
    rotated = env.copy_with(credential_revision: 2_i64)
    provider.acquire(rotated).close
    expect_raises(TLSJobSpec::CP::ApiFailure) { provider.acquire(env) }
    connector.connections.all?(&.closed).should be_true
    provider.close
  end
end

if ENV["CONTROL_TLS_TEST"]? == "1"
  describe "Real TLS Redis ACL and atomic admission" do
    ctx = OpenSSL::SSL::Context::Client.new
    ctx.ca_certificates = ENV["CONTROL_TLS_CA_FILE"]? || "/tmp/joobqui-tls/ca.crt"
    connector = TLSJobSpec::CP::TLSRedisConnector.new(TLSJobSpec::FixturePolicy.new, ctx)
    port = ENV["CONTROL_TLS_TEST_PORT"]? || "6380"
    endpoint = TLSJobSpec::CP::RedisEndpoint.new("rediss://worker:fixture-pass@redis-test.example:#{port}/0")

    it "publishes a real worker schema and admits wire-compatible jobs once" do
      conn = connector.connect(endpoint)
      TLSJobSpec::CP::JobRegistryPublisher.publish(conn, TLSJobSpec::MailJob, "tls-mail")
      global = Channel(Nil).new(128)
      128.times { global.send(nil) }
      pool = TLSJobSpec::CP::RedisPool.new(endpoint, connector, global)
      store = TLSJobSpec::CP::RedisStore.new(pool)
      published = store.registry("TLSJobSpec::MailJob").not_nil!
      published.queue.should eq("tls-mail")
      TLSJobSpec::CP::PayloadValidator.new.validate(published.schema, JSON.parse(%({"message":"hello"})))
      id = UUID.random
      raw = {jid: id.to_s, queue: "tls-mail", status: "Enqueued", retries: 3, max_retries: 3, expires: Time.utc.to_unix_ms + 86400000, error: nil, message: "hello"}.to_json
      before = conn.command(["LLEN", "tls-mail"]).not_nil!.to_i
      2.times { store.admit(id, "a" * 64, "tls-mail", raw).should eq(id.to_s) }
      conn.command(["LLEN", "tls-mail"]).not_nil!.to_i.should eq(before + 1)
      store.receipt(id, "a" * 64).should eq(id.to_s)
      # Customer's real Job class can deserialize the console's wire envelope.
      TLSJobSpec::MailJob.from_json(raw).message.should eq("hello")
      TLSJobSpec::MailJob.from_json(raw).jid.should eq(id)
      expect_raises(TLSJobSpec::CP::ApiFailure) { store.admit(id, "b" * 64, "tls-mail", raw) }
      # Wrong queue types cannot leave a false admission marker behind.
      broken = "broken-#{UUID.random}"
      conn.command(["SET", broken, "wrong-type"])
      failed_id = UUID.random
      expect_raises(TLSJobSpec::CP::ApiFailure) { store.admit(failed_id, "a" * 64, broken, raw) }
      conn.command(["GET", "joobqui:admission:v1:#{failed_id}"]).should be_nil
      store.close
      pool.close
      conn.close
    end

    if database_url = ENV["CONTROL_TEST_DATABASE_URL"]?
      it "submits through Azu and PostgreSQL into the selected TLS Redis database" do
        DB.open(database_url + "?max_pool_size=4") do |db|
          TLSJobSpec::CP::Migrations.run(db)
          box = TLSJobSpec::CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
          state = TLSJobSpec::CP::PostgresControlState.new(db, box)
          account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES ($1,'tls-e2e','unused') RETURNING id", "#{UUID.random}@example.test", as: Int64)
          org = state.organizations.create("tls-#{UUID.random}", "TLS")
          state.organizations.grant(org.id, account, JoobQPro::Tenancy::Role::Operator)
          env = state.environments.create(org.id, "tls", "TLS", "rediss://worker:fixture-pass@redis-test.example:#{port}/3")
          verifier = connector.connect(TLSJobSpec::CP::RedisEndpoint.new("rediss://worker:fixture-pass@redis-test.example:#{port}/3"))
          queue = "e2e-#{UUID.random}"
          TLSJobSpec::CP::JobRegistryPublisher.publish(verifier, TLSJobSpec::MailJob, queue)
          auth = TLSJobSpec::CP::PostgresAuthenticator.new(db)
          token = auth.issue(org.id, account, env.id)
          provider = TLSJobSpec::CP::RedisStoreProvider.new(box, connector)
          app = Azu::App.new
          TLSJobSpec::CP.register_api(app, TLSJobSpec::CP::SubmitJob.new(state.idempotency, TLSJobSpec::CP::PostgresRateLimits.new(db), state.audit))
          client = Azu::Testing::Client.new(app, TLSJobSpec::CP.api_handlers(TLSJobSpec::CP::PostgresReadiness.new(db), "m" * 32, auth, state.environments, provider))
          begin
            headers = HTTP::Headers{"Authorization" => "Bearer #{token}", "Content-Type" => "application/json", "Idempotency-Key" => UUID.random.to_s}
            body = {job_type: "TLSJobSpec::MailJob", queue: queue, payload: {message: "over TLS"}}.to_json
            response = client.post("/v1/environments/#{env.id}/jobs", headers: headers, body: body)
            response.status_code.should eq(202)
            client.post("/v1/environments/#{env.id}/jobs", headers: headers, body: body).body.should eq(response.body)
            verifier.command(["LLEN", queue]).should eq("1")
            raw = verifier.command(["EVAL", "return redis.call('LRANGE',KEYS[1],0,0)[1]", "1", queue]).not_nil!
            job = TLSJobSpec::MailJob.from_json(raw)
            job.message.should eq("over TLS")
            job.jid.to_s.should eq(JSON.parse(response.body)["job_id"].as_s)
            original_db = connector.connect(endpoint)
            original_db.command(["LLEN", queue]).should eq("0")
            original_db.close
          ensure
            client.close
            provider.close
            verifier.close
          end
        end
      end
    end

    it "rejects a wrong ACL password, certificate authority, and hostname" do
      wrong = TLSJobSpec::CP::RedisEndpoint.new("rediss://worker:wrong@redis-test.example:#{port}/0")
      expect_raises(TLSJobSpec::CP::ApiFailure) { connector.connect(wrong) }
      expect_raises(TLSJobSpec::CP::ApiFailure) { TLSJobSpec::CP::TLSRedisConnector.new(TLSJobSpec::FixturePolicy.new).connect(endpoint) }
      mismatch = TLSJobSpec::CP::RedisEndpoint.new("rediss://worker:fixture-pass@other.example:#{port}/0")
      expect_raises(TLSJobSpec::CP::ApiFailure) { connector.connect(mismatch) }
    end
  end
end
