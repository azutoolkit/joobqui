require "spec"
require "../../src/cli/control_plane_cli"
require "azu/testing"

module TenantJobSpec
  alias CP = JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

  class Engine < CP::EngineStore
    property calls = 0
    property failed_reply = false
    property registered = true
    getter jobs = [] of String
    @receipts = {} of UUID => String

    def registry(job_type : String) : CP::PublishedJob?
      @calls += 1
      return nil unless registered && job_type == "MailJob"
      CP::PublishedJob.new("mail", JSON.parse(%({"type":"object","required":["message"],"additionalProperties":false,"properties":{"message":{"type":"string","maxLength":20}}})), 3, 86400000_i64)
    end

    def receipt(id : UUID, fingerprint : String) : String?
      @calls += 1
      return nil unless existing = @receipts[id]?
      raise CP::ApiFailure.new(409, "admission_conflict") unless existing == fingerprint
      id.to_s
    end

    def admit(id : UUID, fingerprint : String, queue : String, wire : String) : String
      unless @receipts.has_key?(id)
        @receipts[id] = fingerprint
        @jobs << wire
      end
      if failed_reply
        @failed_reply = false
        raise CP::ApiFailure.new(503, "redis_outcome_unavailable")
      end
      id.to_s
    end
  end

  class Lease < CP::StoreLease
    getter store : Engine

    def initialize(@store, @on_close : Proc(Nil)); end

    def close : Nil
      @on_close.call
    end
  end

  class Provider < CP::StoreProvider
    @lock = Mutex.new
    getter stores = {} of UUID => Engine
    getter acquisitions = 0
    getter releases = 0

    def acquire(environment : T::Environment) : CP::StoreLease
      @lock.synchronize do
        @acquisitions += 1
        Lease.new(@stores[environment.id] ||= Engine.new, -> { @lock.synchronize { @releases += 1 }; nil })
      end
    end
  end

  class WrongDirectory < T::Directory
    def initialize(@environment : T::Environment); end

    def find(scope : T::Scope) : T::Environment?
      @environment
    end

    def list(organization_id : UUID) : Array(T::Environment)
      [@environment]
    end
  end

  class Limit < CP::RateLimiter
    property enabled = true

    def allow?(bucket : String, limit : Int32, seconds : Int32 = 60) : Bool
      enabled
    end
  end

  def self.body(message = "hello")
    {job_type: "MailJob", queue: "mail", payload: {message: message}}.to_json
  end

  def self.headers(token, key = UUID.random.to_s)
    HTTP::Headers{"Authorization" => "Bearer #{token}", "Content-Type" => "application/json", "Idempotency-Key" => key}
  end
end

alias TJ = TenantJobSpec

describe "Tenant API input and destination boundaries" do
  it "refuses private, reserved, mapped, documentation and transition addresses" do
    %w[127.0.0.1 10.0.0.1 169.254.169.254 172.31.0.1 192.168.0.1 100.64.0.1 192.0.2.1 198.51.100.1 203.0.113.1 224.0.0.1 ::1 ::ffff:127.0.0.1 64:ff9b::a00:1 2002:a00:1:: 2001:db8::1].each do |ip|
      TJ::CP::DestinationPolicy.public?(Socket::IPAddress.new(ip, 6380)).should be_false
    end
    TJ::CP::DestinationPolicy.public?(Socket::IPAddress.new("8.8.8.8", 6380)).should be_true
    TJ::CP::DestinationPolicy.public?(Socket::IPAddress.new("2606:4700::1111", 6380)).should be_true
    endpoint = TJ::CP::RedisEndpoint.new("rediss://acl:p%40ss@redis.example:6380/2")
    endpoint.password.should eq("p@ss")
    endpoint.database.should eq(2)
    endpoint.inspect.should_not contain("p@ss")
    %w[redis://acl:pass@redis.example rediss://redis.example rediss://acl:pass@redis.example?verify=false rediss://acl:p%ZZ@redis.example rediss://acl:pass@redis.example/#fragment].each do |url|
      expect_raises(ArgumentError) { TJ::CP::RedisEndpoint.new(url) }
    end
    policy = TJ::CP::DestinationPolicy.new(->(host : String, port : Int32) { [Socket::IPAddress.new("8.8.8.8", port), Socket::IPAddress.new("10.0.0.1", port)] })
    expect_raises(TJ::CP::ApiFailure) { policy.resolve(endpoint) }
  end

  it "validates payloads and fails closed for remote refs and unused unsupported branches" do
    validator = TJ::CP::PayloadValidator.new
    validator.validate(JSON.parse(%({"type":"object","properties":{"n":{"type":"integer","minimum":9007199254740993}},"required":["n"]})), JSON.parse(%({"n":9007199254740993})))
    expect_raises(TJ::CP::ApiFailure) { validator.validate(JSON.parse(%({"type":"integer","minimum":9007199254740993})), JSON.parse("9007199254740992")) }
    expect_raises(TJ::CP::ApiFailure) { validator.validate(JSON.parse(%({"type":"object","properties":{"unused":{"$ref":"https://internal/schema"}}})), JSON.parse("{}")) }
    expect_raises(TJ::CP::ApiFailure) { validator.validate(JSON.parse(%({"anyOf":[{}, {"pattern":"(a+)+"}]})), JSON.parse(%("a"))) }
  end
end

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  describe "Azu tenant job endpoint" do
    db = DB.open(url + "?max_pool_size=12&checkout_timeout=5")
    Spec.after_suite { db.close }
    TJ::CP::Migrations.run(db)
    box = TJ::CP::SecretBox.new("test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}")
    state = TJ::CP::PostgresControlState.new(db, box)
    auth = TJ::CP::PostgresAuthenticator.new(db)
    provider = TJ::Provider.new
    limiter = TJ::Limit.new
    app = Azu::App.new
    TJ::CP.register_api(app, TJ::CP::SubmitJob.new(state.idempotency, limiter, state.audit))
    client = Azu::Testing::Client.new(app, TJ::CP.api_handlers(TJ::CP::PostgresReadiness.new(db), "m" * 32, auth, state.environments, provider))
    Spec.after_suite { client.close }
    account = db.query_one("INSERT INTO accounts(email,username,password_hash) VALUES ($1,'job-api','unused') RETURNING id", "#{UUID.random}@example.test", as: Int64)
    org = state.organizations.create("jobs-#{UUID.random}", "Jobs")
    other = state.organizations.create("other-#{UUID.random}", "Other")
    state.organizations.grant(org.id, account, TJ::T::Role::Operator)
    env = state.environments.create(org.id, "prod", "Prod", "rediss://acl:secret@redis.example")
    foreign = state.environments.create(other.id, "prod", "Prod", "rediss://acl:secret@redis.example")
    sibling = state.environments.create(org.id, "other", "Other", "rediss://acl:secret@redis.example")
    token = auth.issue(org.id, account, env.id)
    path = "/v1/environments/#{env.id}/jobs"

    it "authenticates before reading a body or acquiring any customer resources" do
      before = provider.acquisitions
      response = client.post(path, headers: HTTP::Headers{"Content-Type" => "application/json"}, body: "x" * 70000)
      response.status_code.should eq(401)
      provider.acquisitions.should eq(before)
      client.post("/v1/environments/#{foreign.id}/jobs", headers: TJ.headers(token), body: TJ.body).status_code.should eq(404)
      client.post("/v1/environments/#{sibling.id}/jobs", headers: TJ.headers(token), body: TJ.body).status_code.should eq(404)
      provider.acquisitions.should eq(before)
      wrong = TJ::WrongDirectory.new(foreign.copy_with(id: env.id))
      isolated = Azu::Testing::Client.new(app, TJ::CP.api_handlers(TJ::CP::PostgresReadiness.new(db), "m" * 32, auth, wrong, provider))
      begin
        isolated.post(path, headers: TJ.headers(token), body: TJ.body).status_code.should eq(404)
        provider.acquisitions.should eq(before)
      ensure
        isolated.close
      end
    end

    it "replays an admission without engine commands and canonicalizes object keys" do
      key = UUID.random.to_s
      first = client.post(path, headers: TJ.headers(token, key), body: TJ.body)
      first.status_code.should eq(202)
      engine = provider.stores[env.id]
      before = engine.calls
      retry_body = %({"payload":{"message":"hello"},"queue":"mail","job_type":"MailJob"})
      replay = client.post(path, headers: TJ.headers(token, key), body: retry_body)
      replay.status_code.should eq(202)
      replay.body.should eq(first.body)
      engine.calls.should eq(before)
      client.post(path, headers: TJ.headers(token, key), body: TJ.body("different")).status_code.should eq(409)
      wire = JSON.parse(engine.jobs.last)
      wire["jid"].as_s.should eq(JSON.parse(first.body)["job_id"].as_s)
      wire["queue"].as_s.should eq("mail")
      wire["status"].as_s.should eq("Enqueued")
      provider.acquisitions.should eq(provider.releases)
      job_id = UUID.new(JSON.parse(first.body)["job_id"].as_s)
      db.query_one("SELECT count(*) FROM control_audit WHERE organization_id=$1 AND environment_id=$2 AND job_id=$3", org.id, env.id, job_id, as: Int64).should eq(2)
    end

    it "keeps simultaneous HTTP contexts isolated and admits one request identity" do
      key = UUID.random.to_s
      before = provider.stores[env.id].jobs.size
      responses = Channel({Int32, String} | Exception).new
      8.times do
        spawn do
          local_client = Azu::Testing::Client.new(app, TJ::CP.api_handlers(TJ::CP::PostgresReadiness.new(db), "m" * 32, auth, state.environments, provider))
          begin
            r = local_client.post(path, headers: TJ.headers(token, key), body: TJ.body)
            responses.send({r.status_code, r.body})
          rescue ex
            responses.send(ex)
          ensure
            local_client.close
          end
        end
      end
      outcomes = Array.new(8) { responses.receive }
      outcomes.each { |o| o.should_not be_a(Exception) }
      statuses = outcomes.map { |o| o.as({Int32, String})[0] }
      statuses.all? { |s| {202, 409}.includes?(s) }.should be_true
      statuses.includes?(202).should be_true
      provider.stores[env.id].jobs.size.should eq(before + 1)
      provider.acquisitions.should eq(provider.releases)
    end

    it "uses distinct scopes for authorized organizations sharing an idempotency key" do
      state.organizations.grant(other.id, account, TJ::T::Role::Operator)
      foreign_token = auth.issue(other.id, account, foreign.id)
      key = UUID.random.to_s
      a = client.post(path, headers: TJ.headers(token, key), body: TJ.body("organization A"))
      b = client.post("/v1/environments/#{foreign.id}/jobs", headers: TJ.headers(foreign_token, key), body: TJ.body("organization B"))
      a.status_code.should eq(202)
      b.status_code.should eq(202)
      a.body.should_not eq(b.body)
      JSON.parse(provider.stores[env.id].jobs.last)["message"].as_s.should eq("organization A")
      JSON.parse(provider.stores[foreign.id].jobs.last)["message"].as_s.should eq("organization B")
    end

    it "recovers after engine admission before PostgreSQL completion, despite registry changes" do
      key = UUID.random.to_s
      engine = provider.stores[env.id]
      before = engine.jobs.size
      engine.failed_reply = true
      client.post(path, headers: TJ.headers(token, key), body: TJ.body).status_code.should eq(503)
      db.exec("UPDATE idempotency_keys SET lease_until=now()-interval '1 second' WHERE organization_id=$1 AND environment_id=$2 AND key=$3", org.id, env.id, key)
      engine.registered = false
      recovered = client.post(path, headers: TJ.headers(token, key), body: TJ.body)
      recovered.status_code.should eq(202)
      engine.jobs.size.should eq(before + 1)
      engine.registered = true
      provider.acquisitions.should eq(provider.releases)
    end

    it "rejects invalid schemas, queues, oversized and deeply nested payloads before admission" do
      before = provider.stores[env.id].jobs.size
      client.post(path, headers: TJ.headers(token), body: TJ.body("x" * 21)).status_code.should eq(422)
      client.post(path, headers: TJ.headers(token), body: TJ.body.sub("mail\"", "wrong\"")).status_code.should eq(422)
      client.post(path, headers: TJ.headers(token), body: "{").status_code.should eq(422)
      client.post(path, headers: TJ.headers(token), body: "x" * 65537).status_code.should eq(413)
      client.post(path, headers: TJ.headers(token), body: "[" * 25 + "0" + "]" * 25).status_code.should eq(422)
      client.post(path, headers: HTTP::Headers{"Authorization" => "Bearer #{token}"}, body: TJ.body).status_code.should eq(415)
      provider.stores[env.id].jobs.size.should eq(before)
    end

    it "limits requests with Retry-After and uses current membership roles and revocation" do
      limiter.enabled = false
      limited = client.post(path, headers: TJ.headers(token), body: TJ.body)
      limited.status_code.should eq(429)
      limited.headers["Retry-After"].should eq("60")
      limiter.enabled = true
      state.organizations.grant(org.id, account, TJ::T::Role::Viewer)
      client.post(path, headers: TJ.headers(token), body: TJ.body).status_code.should eq(403)
      state.organizations.grant(org.id, account, TJ::T::Role::Operator)
      revoked = auth.issue(org.id, account, env.id)
      auth.revoke(revoked)
      client.post(path, headers: TJ.headers(revoked), body: TJ.body).status_code.should eq(401)
      headers = TJ.headers(token)
      headers["X-Organization-ID"] = other.id.to_s
      client.post(path, headers: headers, body: TJ.body).status_code.should eq(401)
    end

    it "supports organization-selected PostgreSQL sessions and serves OpenAPI 3.1" do
      session = TJ::CP::PostgresSessions.new(db).issue(account)
      headers = TJ.headers(session)
      client.post(path, headers: headers, body: TJ.body).status_code.should eq(401)
      headers["X-Organization-ID"] = org.id.to_s
      client.post(path, headers: headers, body: TJ.body).status_code.should eq(202)
      cookie_headers = HTTP::Headers{"Cookie" => "joobqui.control_session=#{session}", "X-Organization-ID" => org.id.to_s, "Content-Type" => "application/json", "Idempotency-Key" => UUID.random.to_s}
      client.post(path, headers: cookie_headers, body: TJ.body).status_code.should eq(403)
      cookie_headers["X-Requested-With"] = "joobqui"
      client.post(path, headers: cookie_headers, body: TJ.body).status_code.should eq(202)
      response = client.get("/v1/openapi.json", headers: TJ.headers(token))
      response.status_code.should eq(200)
      JSON.parse(response.body)["openapi"].as_s.should eq("3.1.0")
      client.post("/api/v1/jobs", headers: TJ.headers(token), body: TJ.body).status_code.should eq(404)
    end
  end
end
