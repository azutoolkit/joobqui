require "./access_support"
require "../../src/services/bootstrap/join"

# Settings → Workers: join tokens (admins in a console session) and the bundle a worker fetches with one.
module JoinSpec
  alias WJ = JoobQUI::Api::WorkerJoin

  FORBIDDEN = %w[SESSION_SECRET JOOBQUI_SECRETS_KEY DATABASE_URL JOOBQUI_BOOTSTRAP_KEY]

  # What the web process's next start would see: the secrets of the web process are there, and must not be sent.
  ENVIRONMENT = {
    "REDIS_HOST" => "redis.internal", "REDIS_PASS" => "redis-very-secret", "REDIS_POOL_SIZE" => "40",
    "JOOBQUI_PAYLOAD_KEYS" => "k1:#{Base64.strict_encode(Bytes.new(32, 3_u8))}", "JOOBQUI_ALLOW_PLAINTEXT_PAYLOADS" => "true",
    "SESSION_SECRET" => "s" * 64, "JOOBQUI_SECRETS_KEY" => "k" * 64, "DATABASE_URL" => "postgres://app:pg-very-secret@db/joobqui",
    "JOOBQUI_BOOTSTRAP_KEY" => Base64.strict_encode(Bytes.new(32, 9_u8)), "SMTP_PASSWORD" => "smtp-very-secret",
    "JOOBQUI_SDK_TOKEN" => "sdk-very-secret",
  }

  class_property environment : Hash(String, String) = ENVIRONMENT.dup
  class_getter store = WJ::MemoryStore.new

  def self.reset : Nil
    @@environment = ENVIRONMENT.dup
    @@store = WJ::MemoryStore.new
    # The failure counts and the refusal marks are in Redis: each example starts without any.
    redis = JoobQ::RedisStore.instance.redis
    {"#{JoobQUI::Api::LoginThrottle::PREFIX}worker-join:*", "#{JoobQUI::Api::LoginThrottle::PREFIX}worker-join-lookup:*",
     "#{JoobQUI::Api::Resources::WorkerJoin::REFUSAL_PREFIX}*"}.each do |pattern|
      redis.keys(pattern).each { |key| redis.del(key.to_s) }
    end
  end

  def self.redis_down : ::Redis::PooledClient
    raise IO::Error.new("Redis is down")
  end

  def self.server(tls : Bool = false) : JoobQUI::Api::Server
    store = @@store
    AccessSpec.server(worker_join: WJ::Setup.new(store, -> { WJ::Bundle.build(JoinSpec.environment) }, tls))
  end

  # One request with a socket peer (*remote*), as the worker's would have.
  def self.call(server, method : String, path : String, headers = {} of String => String, body : String? = nil,
                remote : String? = "127.0.0.1") : ApiSpec::Reply
    request = HTTP::Request.new(method, path, HTTP::Headers.new, body)
    headers.each { |name, value| request.headers[name] = value }
    request.headers["X-Requested-With"] = "joobqui"
    request.headers["Content-Type"] = "application/json" if body
    request.remote_address = Socket::IPAddress.new(remote, 40_000) if remote
    io = IO::Memory.new
    response = HTTP::Server::Response.new(io)
    server.handler.call(HTTP::Server::Context.new(request, response))
    response.close
    parsed = HTTP::Client::Response.from_io(IO::Memory.new(io.to_s))
    ApiSpec::Reply.new(parsed.status_code, parsed.headers, parsed.body)
  end

  def self.create(server, name = "edge-1", days = nil) : ApiSpec::Reply
    AccessSpec.login(JoobQUI::Api::Role::Admin)
    body = days ? {name: name, expires_in_days: days} : {name: name}
    call(server, "POST", "/api/v1/worker-join-tokens", body: body.to_json)
  end

  def self.fetch(server, token : String?, remote : String? = "127.0.0.1", headers = {} of String => String) : ApiSpec::Reply
    ApiSpec.browser.user = nil
    sent = headers.dup
    sent["Authorization"] = "Bearer #{token}" if token
    call(server, "GET", "/api/v1/worker-join/config", sent, remote: remote)
  end
end

describe "worker join tokens" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    JoinSpec.reset
    JoobQUI::Api::Request.client_ip_header = nil
  end

  after_each { JoobQUI::Api::Request.client_ip_header = nil }

  it "are for admins in a console session only, reading included, and every refusal is audited" do
    server = JoinSpec.server
    {
      {"GET", "/api/v1/worker-join-tokens"}, {"POST", "/api/v1/worker-join-tokens"}, {"POST", "/api/v1/worker-join-tokens/1/revoke"},
    }.each do |method, path|
      body = method == "GET" ? nil : %({"name":"x"})
      JoinSpec.call(server, method, path, body: body).status.should eq(401)
      JoinSpec.call(server, method, path, ApiSpec::HEADER, body)["error"]["code"].as_s.should eq("forbidden_role")
      JoinSpec.call(server, method, path, {"Authorization" => "Bearer #{AccessSpec::ENV_ADMIN}"}, body)["error"]["code"].as_s.should eq("session_required")
      AccessSpec.login(JoobQUI::Api::Role::Operator)
      JoinSpec.call(server, method, path, body: body)["error"]["code"].as_s.should eq("forbidden_role")
      ApiSpec.browser.user = nil
    end
    JoinSpec.store.list.should be_empty
    # The refused writes of callers who said who they are are in the audit log, as denied (a stranger's 401 is not).
    refused = AccessSpec.audit.events.select { |event| event.action.includes?("worker-join-tokens") }
    refused.size.should eq(6)
    refused.map(&.outcome).uniq.should eq(["denied"])
  end

  it "shows the token once, keeps only its hash, and audits the creation critically without it" do
    server = JoinSpec.server
    created = JoinSpec.create(server, "edge-1", 30)
    created.status.should eq(201)
    created.headers["Cache-Control"].should eq("no-store")
    secret = created["secret"].as_s
    secret.should match(/\Ajq_join_[0-9a-f]{64}\z/)
    token = created["token"]
    token["hint"].as_s.should eq(secret[8, 4])
    token["status"].as_s.should eq("active")
    token["expires_at"].as_i64.should be > Time.utc.to_unix_ms
    token["created_by"].as_s.should eq("admin@example.com")

    # Only the hash is stored; no listing ever holds the token.
    found = JoinSpec.store.find(Digest::SHA256.hexdigest(secret)).should_not be_nil
    found.token.id.should eq(token["id"].as_i64)
    listed = JoinSpec.call(server, "GET", "/api/v1/worker-join-tokens")
    listed.status.should eq(200)
    listed.headers["Cache-Control"].should eq("no-store")
    listed.body.should_not contain(secret)
    listed.body.should_not contain(secret[8..])
    listed["items"].as_a.size.should eq(1)

    # Critical: the intent row first, then the outcome; neither holds the token.
    rows = AccessSpec.audit.events.select { |event| event.action == "worker_join.create" }
    rows.map(&.outcome).should eq(["pending", "success"])
    rows.last.target.should eq("edge-1")
    rows.last.detail.to_s.should contain("#{secret[8, 4]}…")
    AccessSpec.audit.events.each do |event|
      "#{event.target} #{event.detail}".should_not contain(secret[8..])
    end
  end

  it "refuses a bad name or lifetime, audited as a failure" do
    server = JoinSpec.server
    JoinSpec.create(server, "bad\nname").status.should eq(422)
    JoinSpec.create(server, "ok", 0).status.should eq(422)
    JoinSpec.create(server, "ok", 366)["error"]["message"].as_s.should contain("1 to 365")
    JoinSpec.store.list.should be_empty
    AccessSpec.audit.events.select { |event| event.action == "worker_join.create" }.map(&.outcome).reject("pending").uniq.should eq(["failure"])
  end

  it "allows at most 50 active tokens; a revoked one makes room" do
    server = JoinSpec.server
    50.times { |i| JoinSpec.create(server, "w#{i}").status.should eq(201) }
    JoinSpec.create(server, "one-too-many").status.should eq(409)
    first = JoinSpec.store.list.last
    revoked = JoinSpec.call(server, "POST", "/api/v1/worker-join-tokens/#{first.id}/revoke", body: "{}")
    revoked.status.should eq(200)
    revoked["status"].as_s.should eq("revoked")
    JoinSpec.create(server, "replacement").status.should eq(201)
    AccessSpec.audit.events.select { |event| event.action == "worker_join.revoke" }.map(&.outcome).should eq(["pending", "success"])
    JoinSpec.call(server, "POST", "/api/v1/worker-join-tokens/999/revoke", body: "{}").status.should eq(404)
  end

  it "serves the bundle with the Redis connection and the payload keys, and nothing else: no licence, no Pro key" do
    server = JoinSpec.server
    secret = JoinSpec.create(server)["secret"].as_s
    reply = JoinSpec.fetch(server, secret)
    reply.status.should eq(200)
    reply.headers["Cache-Control"].should eq("no-store")
    bundle = reply.json
    bundle["v"].as_i.should eq(1)
    values = bundle["values"].as_h
    values["REDIS_HOST"].as_s.should eq("redis.internal")
    values["REDIS_PASS"].as_s.should eq("redis-very-secret")
    values["REDIS_POOL_SIZE"].as_s.should eq("40")
    values["JOOBQUI_PAYLOAD_KEYS"].as_s.should start_with("k1:")
    values["JOOBQUI_ALLOW_PLAINTEXT_PAYLOADS"].as_s.should eq("true")
    bundle.as_h.keys.sort.should eq(%w[v values])
    (values.keys & (JoinSpec::FORBIDDEN + %w[SMTP_PASSWORD JOOBQUI_SDK_TOKEN])).should be_empty
    %w[pg-very-secret smtp-very-secret sdk-very-secret].each { |text| reply.body.should_not contain(text) }
    values.keys.all? { |name| JoobQUI::Settings::Catalog.worker_names.includes?(name) }.should be_true
  end

  it "answers 304 to a current copy and a new ETag once the bundle changes" do
    server = JoinSpec.server
    secret = JoinSpec.create(server)["secret"].as_s
    first = JoinSpec.fetch(server, secret)
    etag = first.headers["ETag"]
    JoinSpec.fetch(server, secret, headers: {"If-None-Match" => etag}).status.should eq(304)
    JoinSpec.fetch(server, secret, headers: {"If-None-Match" => %("other")}).status.should eq(200)
    JoinSpec.environment["REDIS_POOL_SIZE"] = "41"
    changed = JoinSpec.fetch(server, secret, headers: {"If-None-Match" => etag})
    changed.status.should eq(200)
    changed.headers["ETag"].should_not eq(etag)
    JoinSpec.fetch(server, secret, headers: {"If-None-Match" => changed.headers["ETag"]}).status.should eq(304)
    # A setting a worker does not read is not part of the bundle: changing it changes nothing for a worker.
    JoinSpec.environment["SMTP_PASSWORD"] = "another-smtp-secret"
    JoinSpec.fetch(server, secret, headers: {"If-None-Match" => changed.headers["ETag"]}).status.should eq(304)
  end

  it "answers one 401 to a malformed, unknown, revoked or expired token, and audits only the known ones" do
    server = JoinSpec.server
    revoked = JoinSpec.create(server, "revoked")
    expired = JoinSpec.create(server, "expired")
    JoinSpec.call(server, "POST", "/api/v1/worker-join-tokens/#{revoked["token"]["id"]}/revoke", body: "{}")
    JoinSpec.store.replace(expired["token"]["id"].as_i64, expires_at: Time.utc.to_unix_ms - 1)
    AccessSpec.audit.events.clear
    answers = [nil, "garbage", "jq_join_#{"0" * 64}", "jq_#{"a" * 64}", revoked["secret"].as_s, expired["secret"].as_s].map do |token|
      JoinSpec.fetch(server, token)
    end
    answers.map(&.status).uniq.should eq([401])
    answers.map { |reply| reply["error"].as_h.reject("request_id") }.uniq.size.should eq(1)
    answers.first["error"]["code"].as_s.should eq("invalid_join_token")
    refusals = AccessSpec.audit.events.select { |event| event.action == "worker_join.refused" }
    refusals.map(&.target).sort.should eq(["expired", "revoked"])
    refusals.map(&.outcome).uniq.should eq(["denied"])
    AccessSpec.audit.events.size.should eq(2)
  end

  it "throttles the failures of a client, but never refuses a working token for them" do
    server = JoinSpec.server
    secret = JoinSpec.create(server)["secret"].as_s
    20.times { JoinSpec.fetch(server, "jq_join_#{Random::Secure.hex(32)}").status.should eq(401) }
    {"jq_join_#{Random::Secure.hex(32)}", "garbage", nil}.each do |token|
      throttled = JoinSpec.fetch(server, token)
      throttled.status.should eq(429)
      throttled.headers["Retry-After"]?.should_not be_nil
    end
    # A worker on the same address with a working token still gets its bundle.
    JoinSpec.fetch(server, secret).status.should eq(200)
    JoinSpec.fetch(server, secret, remote: "::1").status.should eq(200)
  end

  it "caps the lookups of a client before the database is asked, so a flood of made-up tokens cannot hold the pool" do
    server = JoinSpec.server
    secret = JoinSpec.create(server)["secret"].as_s
    cap = JoobQUI::Api::Resources::WorkerJoin::LOOKUPS_PER_MINUTE
    cap.times { JoinSpec.fetch(server, "jq_join_#{Random::Secure.hex(32)}").status.should be >= 401 }
    JoinSpec.store.finds.should eq(cap)
    flooded = JoinSpec.fetch(server, "jq_join_#{Random::Secure.hex(32)}")
    flooded.status.should eq(429)
    flooded.headers["Retry-After"]?.should_not be_nil
    # Past the cap even a working token waits (a fleet asks a few times a minute per worker, far below it), and the
    # store is not asked at all.
    JoinSpec.fetch(server, secret).status.should eq(429)
    JoinSpec.store.finds.should eq(cap)
    # Another address is not held back.
    JoobQUI::Api::Request.client_ip_header = "X-Real-IP"
    JoinSpec.fetch(JoinSpec.server(tls: true), secret, remote: "10.0.0.2", headers: {"X-Real-IP" => "203.0.113.9"}).status.should eq(200)
  end

  it "does not audit a known token's refusal while the client is held back, nor when Redis cannot mark it" do
    server = JoinSpec.server
    created = JoinSpec.create(server, "gone")
    id = created["token"]["id"].as_i64
    JoinSpec.call(server, "POST", "/api/v1/worker-join-tokens/#{id}/revoke", body: "{}")
    AccessSpec.audit.events.clear
    JoobQUI::Api::Resources::WorkerJoin::FAILURES_PER_MINUTE.times { JoinSpec.fetch(server, "jq_join_#{Random::Secure.hex(32)}") }
    JoinSpec.fetch(server, created["secret"].as_s).status.should eq(429)
    AccessSpec.audit.events.count { |event| event.action == "worker_join.refused" }.should eq(0)
    # The mark was not used up either: the first refusal answered once the client may ask again is audited.
    redis = JoobQ::RedisStore.instance.redis
    redis.exists("#{JoobQUI::Api::Resources::WorkerJoin::REFUSAL_PREFIX}#{id}").should eq(0)
    # The failure window passes (its count in Redis goes): the next refusal is answered, and audited once.
    redis.keys("#{JoobQUI::Api::LoginThrottle::PREFIX}worker-join:*").each { |key| redis.del(key.to_s) }
    JoinSpec.fetch(server, created["secret"].as_s).status.should eq(401)
    refused = AccessSpec.audit.events.select { |event| event.action == "worker_join.refused" }
    refused.size.should eq(1)
    refused.first.target.should eq("gone")
    redis.exists("#{JoobQUI::Api::Resources::WorkerJoin::REFUSAL_PREFIX}#{id}").should eq(1)
    # Without Redis no refusal is audited (a revoked worker keeps asking; the log must not fill up meanwhile).
    JoobQUI::Api::Resources::WorkerJoin.first_refusal(id, ->JoinSpec.redis_down).should be_false
  end

  it "lists every active token, however old, then the most recent revoked or expired ones" do
    store = JoinSpec.store
    old = store.create("old-active", "0" * 64, "ab12", "admin@example.com", nil, 1_000).not_nil!
    (JoinSpec::WJ::HISTORY + 300).times do |i|
      token = store.create("revoked-#{i}", Random::Secure.hex(32), "ab12", "admin@example.com", nil, 1_000).not_nil!
      store.revoke(token.id)
    end
    AccessSpec.login(JoobQUI::Api::Role::Admin)
    items = JoinSpec.call(JoinSpec.server, "GET", "/api/v1/worker-join-tokens")["items"].as_a
    items.first["id"].as_i64.should eq(old.id)
    items.size.should eq(1 + JoinSpec::WJ::HISTORY)
    items[1]["name"].as_s.should eq("revoked-#{JoinSpec::WJ::HISTORY + 299}")
  end

  it "audits a refused known token at most once an hour" do
    server = JoinSpec.server
    created = JoinSpec.create(server, "gone")
    JoinSpec.call(server, "POST", "/api/v1/worker-join-tokens/#{created["token"]["id"]}/revoke", body: "{}")
    AccessSpec.audit.events.clear
    3.times { JoinSpec.fetch(server, created["secret"].as_s).status.should eq(401) }
    AccessSpec.audit.events.count { |event| event.action == "worker_join.refused" }.should eq(1)
  end

  it "refuses plain HTTP unless the caller is on this host" do
    server = JoinSpec.server
    secret = JoinSpec.create(server)["secret"].as_s
    remote = JoinSpec.fetch(server, secret, remote: "203.0.113.9")
    remote.status.should eq(403)
    remote["error"]["code"].as_s.should eq("https_required")
    remote["error"]["message"].as_s.should contain("JOOBQUI_CLIENT_IP_HEADER")
    JoinSpec.fetch(server, secret, remote: nil).status.should eq(403)
    # A proxy's word is taken only once a trusted proxy is declared.
    JoinSpec.fetch(server, secret, remote: "203.0.113.9", headers: {"X-Forwarded-Proto" => "https"}).status.should eq(403)
    JoobQUI::Api::Request.client_ip_header = "X-Real-IP"
    JoinSpec.fetch(server, secret, remote: "10.0.0.2", headers: {"X-Forwarded-Proto" => "https", "X-Real-IP" => "203.0.113.9"}).status.should eq(200)
    # A proxy on this host forwarding a caller from elsewhere over plain HTTP is not "this host".
    JoinSpec.fetch(server, secret, remote: "127.0.0.1", headers: {"X-Real-IP" => "203.0.113.9"}).status.should eq(403)
    JoobQUI::Api::Request.client_ip_header = nil
    JoinSpec.fetch(server, secret, remote: "::ffff:127.0.0.1").status.should eq(200)
    # The same proxy with no client header declared: the peer is loopback, but any forwarding header says it is a proxy,
    # and its X-Forwarded-Proto is not believed (nor is Forwarded, ever).
    {
      {"X-Forwarded-For" => "203.0.113.9"}, {"X-Forwarded-Proto" => "https"}, {"Forwarded" => "for=203.0.113.9;proto=https"},
      {"X-Forwarded-Host" => "jobs.example.com"},
    }.each do |forwarded|
      JoinSpec.fetch(server, secret, remote: "127.0.0.1", headers: forwarded).status.should eq(403)
    end
    JoobQUI::Api::Request.client_ip_header = "X-Real-IP"
    JoinSpec.fetch(server, secret, remote: "10.0.0.2", headers: {"Forwarded" => "proto=https", "X-Real-IP" => "203.0.113.9"}).status.should eq(403)
    JoobQUI::Api::Request.client_ip_header = nil
    # Served over this process's own TLS, from anywhere.
    JoinSpec.fetch(JoinSpec.server(tls: true), secret, remote: "203.0.113.9").status.should eq(200)
  end

  it "notes a use at most once a minute, and audits the first one" do
    server = JoinSpec.server
    secret = JoinSpec.create(server)["secret"].as_s
    3.times { JoinSpec.fetch(server, secret).status.should eq(200) }
    JoinSpec.store.touches.should eq(1)
    token = JoinSpec.store.list.first
    token.last_used_from.should eq("127.0.0.1")
    AccessSpec.audit.events.count { |event| event.action == "worker_join.first_use" }.should eq(1)
    JoinSpec.store.replace(token.id, last_used_at: Time.utc.to_unix_ms - 61_000)
    JoinSpec.fetch(server, secret)
    JoinSpec.store.touches.should eq(2)
    AccessSpec.audit.events.count { |event| event.action == "worker_join.first_use" }.should eq(1)
  end

  it "is a capability of the self-hosted server only" do
    JoinSpec.call(JoinSpec.server, "GET", "/api/v1/capabilities")["features"]["worker_join"].as_bool.should be_true
    JoinSpec.call(AccessSpec.server(worker_join: nil), "GET", "/api/v1/capabilities")["features"]["worker_join"].as_bool.should be_false
  end
end

describe "the join bundle of the self-hosted server" do
  it "holds what the next start would see, and never the web process's own secrets" do
    env = JoinSpec::ENVIRONMENT.dup
    dir = File.tempname("joobqui-join-bundle")
    store = JoobQUI::Settings::MemoryStore.new
    checked = JoobQUI::Bootstrap::ConnectionCheck::Result.new(false, "Not tested.")
    admin = JoobQUI::Settings::Admin.new(JoobQUI::Bootstrap::Store.new(dir, {} of String => String), store,
      JoobQUI::Settings::NoSealer.new, env: env, operator: Set{"REDIS_HOST"}, started: {} of String => String?,
      redis_check: ->(_values : Hash(String, String)) { checked }, postgres_check: ->(_url : String) { checked },
      smtp_check: ->(_values : Hash(String, String), _to : String) { checked })
    # Saved in the console, waiting for a restart of the web process: the worker gets it already.
    store.put("REDIS_POOL_SIZE", "77", "admin")
    bundle = JoobQUI::Settings.worker_bundle(admin)
    bundle.values["REDIS_POOL_SIZE"].should eq("77")
    bundle.values["REDIS_HOST"].should eq("redis.internal")
    bundle.values["JOOBQUI_PAYLOAD_KEYS"].should start_with("k1:")
    (bundle.values.keys & JoinSpec::FORBIDDEN).should be_empty
    bundle.to_json.should_not contain("pg-very-secret")
    bundle.to_json.should_not contain("smtp-very-secret")
    JSON.parse(bundle.to_json).as_h.keys.sort.should eq(%w[v values])
  end

  it "is read by a worker as sent: the server's document and the worker's parser agree" do
    sent = JoobQUI::Api::WorkerJoin::Bundle.build(JoinSpec::ENVIRONMENT)
    read = JoobQUI::Bootstrap::Join.parse(sent.to_json, sent.etag)
    read.values.should eq(sent.values)
    read.etag.should eq(sent.etag)
  end
end
