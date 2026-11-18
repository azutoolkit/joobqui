require "spec"
require "file_utils"
require "./support/tls_redis"
require "../src/services/bootstrap/setup_server"
require "../src/services/bootstrap/enrollment"

private alias B = JoobQUI::Bootstrap

private def with_dir(&)
  dir = File.join(Dir.tempdir, "joobqui-bootstrap-#{Random::Secure.hex(6)}")
  begin
    yield dir
  ensure
    FileUtils.rm_rf(dir)
  end
end

private def call(server : B::SetupServer, method : String, path : String, body : String? = nil, cookie : String? = nil, csrf = true, browser : String? = nil) : HTTP::Client::Response
  headers = HTTP::Headers.new
  headers["X-Requested-With"] = "joobqui" if csrf
  headers["Content-Type"] = "application/json" if body
  sent = [cookie.try { |value| "#{B::SetupCode::COOKIE}=#{value}" }, browser].compact
  headers["Cookie"] = sent.join("; ") unless sent.empty?
  request = HTTP::Request.new(method, path, headers, body)
  io = IO::Memory.new
  response = HTTP::Server::Response.new(io)
  server.call(HTTP::Server::Context.new(request, response))
  response.close
  io.rewind
  HTTP::Client::Response.from_io(io)
end

# Waits (briefly) until the wizard's connect fiber reached *status*.
private def wait_for(server : B::SetupServer, cookie : String, status : String) : JSON::Any
  50.times do
    state = JSON.parse(call(server, "GET", "/api/v1/setup", cookie: cookie).body)
    return state if state["connect"].as_h?.try(&.["status"]?) == status
    sleep 10.milliseconds
  end
  raise "connect never reached #{status}"
end

private NO_PAUSE = ->(_span : Time::Span) { Fiber.yield; nil }

private def session_cookie(response : HTTP::Client::Response) : String?
  response.cookies[B::SetupCode::COOKIE]?.try(&.value)
end

private def redis_values
  {"host" => ENV["REDIS_HOST"]? || "localhost", "port" => (ENV["REDIS_PORT"]? || "6379").to_i}
end

private def database_url : String
  ENV["DATABASE_URL"]? || "postgres://localhost/joobqui_spec"
end

describe JoobQUI::Bootstrap::Store do
  it "seals the settings and opens them again with the same key" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      store.exists?.should be_false
      store.load.should be_nil
      saved = store.save({"DATABASE_URL" => "postgres://u:secret@db/q"})
      saved.config_version.should eq(1)
      File.read(store.path).includes?("secret").should be_false
      (File.info(store.path).permissions.value & 0o077).should eq(0)
      (File.info(File.join(dir, B::Store::KEY_FILE)).permissions.value & 0o077).should eq(0)
      store.load.not_nil!.values.should eq({"DATABASE_URL" => "postgres://u:secret@db/q"})
      store.save({"A" => "b"}).config_version.should eq(2)
      Dir.children(dir).sort.should eq([B::Store::FILE, B::Store::KEY_FILE].sort) # no temporary files left
    end
  end

  it "refuses a changed file, another key, and a missing key" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      store.save({"X" => "1"})
      json = JSON.parse(File.read(store.path)).as_h
      data = Base64.decode(json["data"].as_s)
      data[0] ^= 1
      json["data"] = JSON::Any.new(Base64.strict_encode(data))
      File.write(store.path, json.to_json)
      expect_raises(B::Invalid, /cannot be opened/) { store.load }

      # A file sealed with another key (the key file still holds the first one).
      File.write(store.path, store.seal(B::Document.new({"X" => "1"}), Random::Secure.random_bytes(32)))
      expect_raises(B::Invalid, /cannot be opened/) { store.load }
      File.write(store.path, "[1, 2]")
      expect_raises(B::Invalid, /unknown format/) { store.load }
      File.delete(File.join(dir, B::Store::KEY_FILE))
      expect_raises(B::Invalid, /key is missing/) { store.load }
    end
  end

  it "uses JOOBQUI_BOOTSTRAP_KEY instead of a key file, and refuses a malformed one" do
    with_dir do |dir|
      key = Base64.strict_encode(Random::Secure.random_bytes(32))
      store = B::Store.new(dir, {"JOOBQUI_BOOTSTRAP_KEY" => key})
      store.save({"X" => "1"})
      File.exists?(File.join(dir, B::Store::KEY_FILE)).should be_false
      store.load.not_nil!.values["X"].should eq("1")
      expect_raises(B::Invalid, /32 bytes/) { B::Store.new(dir, {"JOOBQUI_BOOTSTRAP_KEY" => "short"}).load }
    end
  end
end

describe JoobQUI::Bootstrap do
  it "fills only what the environment leaves unset, and records what the environment set" do
    env = {"DATABASE_URL" => "postgres://from-env/q"}
    filled = B.apply(B::Document.new({"DATABASE_URL" => "postgres://saved/q", "SESSION_SECRET" => "s"}), env)
    filled.should eq(["SESSION_SECRET"])
    env["DATABASE_URL"].should eq("postgres://from-env/q")
    B.from_environment.includes?("DATABASE_URL").should be_true
  end

  it "runs the wizard only for the web process with nothing saved and nothing configured (no licence needed)" do
    empty = {} of String => String
    none = [] of String
    B.setup_required?(nil, none, empty, license_required: false).should be_true
    B.setup_required?(nil, ["--worker"], empty, license_required: false).should be_false
    B.setup_required?(nil, ["accounts:create"], empty, license_required: false).should be_false
    B.setup_required?(nil, none, {"DATABASE_URL" => "postgres://x/y"}, license_required: false).should be_false
    # A Redis-only deployment (no PostgreSQL) keeps starting from its environment.
    B.setup_required?(nil, none, {"REDIS_HOST" => "redis"}, license_required: false).should be_false
    B.setup_required?(nil, none, {"REDIS_URL" => "redis://redis"}, license_required: false).should be_false
    B.setup_required?(nil, none, {"JOOBQUI_SETUP" => "off"}, license_required: false).should be_false
    B.setup_required?(B::Document.new({"DATABASE_URL" => "postgres://x/y"}), none, empty, license_required: false).should be_false
    # An empty variable (compose's ${NAME:-}) is not a setting.
    B.setup_required?(nil, none, {"DATABASE_URL" => "", "REDIS_HOST" => " "}, license_required: false).should be_true
  end

  it "runs the wizard to connect a server that has no licence, whatever else configures it" do
    none = [] of String
    configured = {"DATABASE_URL" => "postgres://x/y"}
    B.setup_required?(nil, none, configured).should be_true
    B.setup_required?(B::Document.new({"DATABASE_URL" => "postgres://x/y"}), none, {} of String => String).should be_true
    B.setup_required?(B::Document.new({"DATABASE_URL" => "postgres://x/y"}, license: "jq_lic_x"), none, {} of String => String).should be_false
    B.setup_required?(nil, ["--worker"], configured).should be_false
    B.setup_required?(nil, none, configured.merge({"JOOBQUI_SETUP" => "off"})).should be_false
    # A licence saved before the connections were: the wizard is not done yet.
    B.setup_required?(B::Document.new({} of String => String, license: "jq_lic_x"), none, {} of String => String).should be_true
  end

  it "fills a variable the environment set empty" do
    env = {"DATABASE_URL" => ""}
    B.apply(B::Document.new({"DATABASE_URL" => "postgres://saved/q"}), env).should eq(["DATABASE_URL"])
    env["DATABASE_URL"].should eq("postgres://saved/q")
  end

  it "generates no secret that would replace one the environment already relies on" do
    B.secrets_to_generate({} of String => String).keys.sort.should eq(B::GENERATED.sort)
    B.secrets_to_generate({"JOOBQ_PAYLOAD_KEY" => "k:x"}).has_key?("JOOBQUI_PAYLOAD_KEYS").should be_false
    with_session = B.secrets_to_generate({"SESSION_SECRET" => "s" * 64})
    with_session.has_key?("SESSION_SECRET").should be_false
    with_session.has_key?("JOOBQUI_SECRETS_KEY").should be_false
    B.secrets_to_generate({"SESSION_SECRET" => ""}).has_key?("SESSION_SECRET").should be_true
  end

  it "generates the server's own secrets" do
    secrets = B.generated_secrets
    secrets.keys.sort.should eq(B::GENERATED.sort)
    secrets["SESSION_SECRET"].size.should eq(64)
    secrets["JOOBQUI_PAYLOAD_KEYS"].should start_with("k1:")
    B.generated_secrets["SESSION_SECRET"].should_not eq(secrets["SESSION_SECRET"])
  end

  # Connected on the setup page, then restarted before "Save and start" with the connections in the environment: the
  # page is not shown again, and the start used to stop on the missing SESSION_SECRET.
  it "generates the secrets of a server whose licence was saved without them, once, keeping what was saved" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      store.save({"JOOBQUI_PUBLIC_URL" => "https://q.example"}, "the-licence", "the-installation-key")
      env = {"DATABASE_URL" => "postgres://from-env/q", "REDIS_HOST" => "redis"}
      B.complete_secrets(store, env).sort.should eq(B::GENERATED.sort)
      B::GENERATED.each { |name| env[name]?.should_not be_nil }
      saved = store.load.not_nil!
      saved.license.should eq("the-licence")
      saved.installation_key.should eq("the-installation-key")
      saved.values["JOOBQUI_PUBLIC_URL"].should eq("https://q.example")
      saved.values.has_key?("DATABASE_URL").should be_false # the environment's connections stay the environment's
      saved.values["SESSION_SECRET"].should eq(env["SESSION_SECRET"])

      # The next start reads them from the file and makes no new ones.
      again = {"DATABASE_URL" => "postgres://from-env/q"}
      B.apply(saved, again)
      B.complete_secrets(store, again).should be_empty
      again["SESSION_SECRET"].should eq(env["SESSION_SECRET"])
      store.load.not_nil!.config_version.should eq(saved.config_version)
    end
  end

  it "takes the secrets another instance saved a moment ago instead of making its own" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      store.save({"SESSION_SECRET" => "made-by-the-first-instance", "JOOBQUI_SECRETS_KEY" => "k"}, "the-licence")
      env = {} of String => String # this instance read the file before the first one saved
      B.complete_secrets(store, env).sort.should eq(["JOOBQUI_SECRETS_KEY", "SESSION_SECRET"])
      env["SESSION_SECRET"].should eq("made-by-the-first-instance")
      store.load.not_nil!.config_version.should eq(1)
    end
  end

  it "generates nothing for a server that has its SESSION_SECRET, or that saved nothing" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      B.complete_secrets(store, {} of String => String).should be_empty # nothing saved: the setup page's job
      store.exists?.should be_false
      store.save({"JOOBQUI_PUBLIC_URL" => "https://q.example"}, "the-licence")
      env = {"SESSION_SECRET" => "the-operators-own"}
      B.complete_secrets(store, env).should be_empty
      env.has_key?("JOOBQUI_PAYLOAD_KEYS").should be_false # no new key that would stop opening what an existing one sealed
      store.load.not_nil!.values.has_key?("SESSION_SECRET").should be_false
    end
  end
end

describe JoobQUI::Bootstrap::SetupCode do
  it "accepts the code however it is typed, throttles wrong tries, and signs an expiring session" do
    now = Time.utc
    instant = Time.instant
    code = B::SetupCode.new("ABCD-EFGH-JKLM", -> { now }, -> { instant })
    code.check("abcd efgh jklm").should eq(:ok)
    10.times { code.check("ABCD-EFGH-JKLM").should eq(:ok) } # right codes are not counted
    code.check("WRONG").should eq(:wrong)
    (B::SetupCode::MAX_ATTEMPTS - 1).times { code.check("WRONG") }
    code.check("ABCD-EFGH-JKLM").should eq(:throttled)
    instant += 61.seconds
    code.check("ABCDEFGHJKLM").should eq(:ok)

    token = code.session_token
    code.valid_session?(token).should be_true
    code.valid_session?(token.sub(/.$/, token[-1] == 'a' ? "b" : "a")).should be_false
    code.valid_session?(B::SetupCode.new("ABCD-EFGH-JKLM").session_token).should be_false # another process's key
    now += 31.minutes
    code.valid_session?(token).should be_false
  end

  it "makes codes of twelve unambiguous characters" do
    B::SetupCode.generate.should match(/\A[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{4}\z/)
  end
end

private def expect_certificate_refused(result : JoobQUI::Bootstrap::ConnectionCheck::Result) : Nil
  result.ok.should be_false
  result.message.should contain("certificate")
  result.message.should contain("not trusted")
  result.message.should_not contain("SSL_connect")
  result.message.should_not contain("rediss://")
end

describe JoobQUI::Bootstrap::ConnectionCheck do
  it "never repeats a password or a URL in its messages" do
    B::ConnectionCheck.scrub("auth failed for s3cret at postgres://u:s3cret@h/db", ["s3cret"]).should eq("auth failed for [hidden] at [url]")
  end

  it "says when Redis is too old" do
    B::ConnectionCheck.too_old?("6.0.9").should be_true
    B::ConnectionCheck.too_old?("6.2.0").should be_false
    B::ConnectionCheck.too_old?("7.4.1").should be_false
    B::ConnectionCheck.too_old?("").should be_false
  end

  it "turns an error that echoes a secret into a message without it" do
    result = B::ConnectionCheck.within("Redis", ["hunter22"]) { raise "WRONGPASS hunter22 rejected for redis://u:hunter22@h" }
    result.ok.should be_false
    result.message.should eq("Redis: WRONGPASS [hidden] rejected for [url]")
  end

  it "reports refused connections and a wrong scheme" do
    B::ConnectionCheck.redis({"REDIS_HOST" => "127.0.0.1", "REDIS_PORT" => "1"}).ok.should be_false
    B::ConnectionCheck.postgres("postgres://joe@127.0.0.1:1/nowhere").ok.should be_false
    B::ConnectionCheck.postgres("mysql://x").ok.should be_false
  end

  it "keeps the connection error for an unreachable Redis, without a certificate hint" do
    result = B::ConnectionCheck.redis({"REDIS_URL" => "rediss://localhost:1"})
    result.ok.should be_false
    result.message.should_not contain("certificate")
    result.message.should_not contain("rediss://")
  end

  describe "a TLS Redis whose certificate is refused" do
    before_all { TlsRedis.start }
    after_all { TlsRedis.stop }

    it "names the host name and REDIS_CA_FILE when the certificate is for another name" do
      tls = TlsRedis.fixture
      result = B::ConnectionCheck.redis({"REDIS_URL" => "rediss://localhost:#{tls.wrong.port}", "REDIS_CA_FILE" => tls.ca})
      expect_certificate_refused(result)
      result.message.should contain("localhost")
      result.message.should contain("REDIS_CA_FILE")
    end

    it "says the certificate is not trusted when the chain does not verify" do
      tls = TlsRedis.fixture
      result = B::ConnectionCheck.redis({"REDIS_URL" => "rediss://localhost:#{tls.right.port}"})
      expect_certificate_refused(result)
      result.message.should contain("REDIS_CA_FILE")
    end

    it "still connects when the CA file signed the certificate for the name" do
      tls = TlsRedis.fixture
      result = B::ConnectionCheck.redis({"REDIS_URL" => "rediss://localhost:#{tls.right.port}", "REDIS_CA_FILE" => tls.ca})
      result.ok.should be_true
      result.message.should start_with("Connected to Redis")
    end
  end
end

describe JoobQUI::Bootstrap::SetupServer do
  it "serves only the wizard: health says setup_required, other API calls 503, other paths redirect" do
    with_dir do |dir|
      server = B::SetupServer.new(B::Store.new(dir, {} of String => String), {} of String => String, restart: -> { })
      health = call(server, "GET", "/joobq/health/check")
      health.status_code.should eq(200)
      JSON.parse(health.body)["status"].should eq("setup_required")
      call(server, "GET", "/api/v1/queues").status_code.should eq(503)
      JSON.parse(call(server, "GET", "/api/v1/session").body)["error"]["code"].should eq("setup_required")
      root = call(server, "GET", "/")
      root.status_code.should eq(302)
      root.headers["Location"].should eq("/ui/setup")
      JSON.parse(call(server, "GET", "/api/v1/setup").body)["code_verified"].should be_false
    end
  end

  describe "liveness and readiness probes" do
    # The raw bytes written for a request, to see exactly what HEAD sends (no body).
    probe_raw = ->(server : B::SetupServer, method : String, path : String) do
      io = IO::Memory.new
      response = HTTP::Server::Response.new(io)
      server.call(HTTP::Server::Context.new(HTTP::Request.new(method, path), response))
      response.close
      io.to_s
    end

    it "answers GET /healthz with 200 ok, without redirecting, a cookie or the setup code" do
      with_dir do |dir|
        server = B::SetupServer.new(B::Store.new(dir, {} of String => String), {} of String => String, restart: -> { })
        response = call(server, "GET", "/healthz", csrf: false)
        response.status_code.should eq(200)
        response.headers["Location"]?.should be_nil
        response.headers["Content-Type"].should start_with("application/json")
        JSON.parse(response.body)["status"].should eq("ok")
      end
    end

    it "answers GET /readyz with 503 setup_required, without redirecting, a cookie or the setup code" do
      with_dir do |dir|
        server = B::SetupServer.new(B::Store.new(dir, {} of String => String), {} of String => String, restart: -> { })
        response = call(server, "GET", "/readyz", csrf: false)
        response.status_code.should eq(503)
        response.headers["Location"]?.should be_nil
        response.headers["Content-Type"].should start_with("application/json")
        JSON.parse(response.body)["status"].should eq("setup_required")
      end
    end

    it "answers HEAD with the same statuses and an empty body" do
      with_dir do |dir|
        server = B::SetupServer.new(B::Store.new(dir, {} of String => String), {} of String => String, restart: -> { })
        {"/healthz" => 200, "/readyz" => 503}.each do |path, status|
          raw = probe_raw.call(server, "HEAD", path)
          raw.should start_with("HTTP/1.1 #{status} ")
          raw.should_not contain("Location:")
          raw.split("\r\n\r\n", 2).last.should eq("")
        end
      end
    end

    it "refuses other methods on both paths with 405 and Allow: GET, HEAD" do
      with_dir do |dir|
        server = B::SetupServer.new(B::Store.new(dir, {} of String => String), {} of String => String, restart: -> { })
        {"/healthz", "/readyz"}.each do |path|
          {"POST", "PUT", "DELETE"}.each do |method|
            response = call(server, method, path)
            response.status_code.should eq(405)
            response.headers["Allow"].should eq("GET, HEAD")
            response.headers["Location"]?.should be_nil
          end
        end
      end
    end

    it "leaves /joobq/health/check unchanged" do
      with_dir do |dir|
        server = B::SetupServer.new(B::Store.new(dir, {} of String => String), {} of String => String, restart: -> { })
        health = call(server, "GET", "/joobq/health/check", csrf: false)
        health.status_code.should eq(200)
        JSON.parse(health.body)["status"].should eq("setup_required")
      end
    end
  end

  it "needs the code (and the CSRF header) before it tests or saves anything" do
    with_dir do |dir|
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      server = B::SetupServer.new(B::Store.new(dir, {} of String => String), {} of String => String, code: code, restart: -> { })
      body = {redis: redis_values, database_url: database_url, public_url: "https://q.example"}.to_json
      call(server, "POST", "/api/v1/setup/test", body).status_code.should eq(401)
      call(server, "POST", "/api/v1/setup/complete", body).status_code.should eq(401)
      call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json, csrf: false).status_code.should eq(403)
      call(server, "POST", "/api/v1/setup/code", {code: "nope"}.to_json).status_code.should eq(422)
      right = call(server, "POST", "/api/v1/setup/code", {code: "abcd-efgh-jklm"}.to_json)
      right.status_code.should eq(200)
      cookie = session_cookie(right).not_nil!
      right.cookies[B::SetupCode::COOKIE].http_only.should be_true
      JSON.parse(call(server, "GET", "/api/v1/setup", cookie: cookie).body)["code_verified"].should be_true
      File.exists?(File.join(dir, B::Store::FILE)).should be_false
    end
  end

  it "tests the connections, refuses what does not work, then saves and restarts" do
    with_dir do |dir|
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      restarted = ::Channel(Nil).new(1)
      store = B::Store.new(dir, {} of String => String)
      server = B::SetupServer.new(store, {} of String => String, code: code, restart: -> { restarted.send(nil) })
      cookie = session_cookie(call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json)).not_nil!

      tested = JSON.parse(call(server, "POST", "/api/v1/setup/test", {redis: redis_values, database_url: database_url}.to_json, cookie: cookie).body)
      tested["redis"]["ok"].should be_true
      tested["database"]["ok"].should be_true

      bad = call(server, "POST", "/api/v1/setup/complete", {redis: {host: "127.0.0.1", port: 1}, database_url: database_url, public_url: "http://q.example/path"}.to_json, cookie: cookie)
      bad.status_code.should eq(422)
      details = JSON.parse(bad.body)["error"]["details"]
      details["public_url"]?.should_not be_nil
      details["redis"]?.should_not be_nil
      store.exists?.should be_false

      good = call(server, "POST", "/api/v1/setup/complete", {redis: redis_values, database_url: database_url, public_url: "https://q.example/"}.to_json, cookie: cookie)
      good.status_code.should eq(202)
      select
      when restarted.receive
      when timeout(5.seconds) then fail "the server did not restart"
      end
      values = store.load.not_nil!.values
      values["JOOBQUI_PUBLIC_URL"].should eq("https://q.example")
      values["DATABASE_URL"].should eq(database_url)
      values["REDIS_HOST"].should eq(redis_values["host"])
      values["SESSION_SECRET"].size.should eq(64)
      values.has_key?("JOOBQUI_SECRETS_KEY").should be_true
    end
  end

  it "leaves what the environment sets to the environment, and shows it locked" do
    with_dir do |dir|
      env = {"DATABASE_URL" => database_url, "SESSION_SECRET" => "from-env-0123456789abcdef0123456789abcdef"}
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      store = B::Store.new(dir, env)
      server = B::SetupServer.new(store, env, code: code, restart: -> { })
      cookie = session_cookie(call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json)).not_nil!
      JSON.parse(call(server, "GET", "/api/v1/setup", cookie: cookie).body)["locked"].as_a.map(&.as_s).should eq(["DATABASE_URL"])
      call(server, "POST", "/api/v1/setup/complete", {redis: redis_values, database_url: "postgres://ignored/x", public_url: "https://q.example"}.to_json, cookie: cookie).status_code.should eq(202)
      values = store.load.not_nil!.values
      values.has_key?("DATABASE_URL").should be_false
      values.has_key?("SESSION_SECRET").should be_false
    end
  end
  it "throttles wrong codes, and marks the cookie Secure behind an https proxy" do
    with_dir do |dir|
      server = B::SetupServer.new(B::Store.new(dir, {} of String => String), {} of String => String, code: B::SetupCode.new("ABCD-EFGH-JKLM"), restart: -> { })
      B::SetupCode::MAX_ATTEMPTS.times { call(server, "POST", "/api/v1/setup/code", {code: "nope"}.to_json) }
      call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json).status_code.should eq(429)

      other = B::SetupServer.new(B::Store.new(dir, {} of String => String), {} of String => String, code: B::SetupCode.new("ABCD-EFGH-JKLM"), restart: -> { })
      headers = HTTP::Headers{"X-Requested-With" => "joobqui", "X-Forwarded-Proto" => "https", "Content-Type" => "application/json"}
      io = IO::Memory.new
      response = HTTP::Server::Response.new(io)
      other.call(HTTP::Server::Context.new(HTTP::Request.new("POST", "/api/v1/setup/code", headers, {code: "ABCD-EFGH-JKLM"}.to_json), response))
      response.close
      io.rewind
      cookie = HTTP::Client::Response.from_io(io).cookies[B::SetupCode::COOKIE]
      cookie.secure.should be_true
      cookie.samesite.should eq(HTTP::Cookie::SameSite::Strict)
    end
  end

  it "suggests the addresses the operator named, without a password, once the code was entered" do
    with_dir do |dir|
      env = {"JOOBQUI_SETUP_SUGGEST_REDIS_URL"    => "redis://redis:6379",
             "JOOBQUI_SETUP_SUGGEST_DATABASE_URL" => "postgres://joobqui:pg-very-secret@postgres:5432/joobqui?password=also-secret"}
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      server = B::SetupServer.new(B::Store.new(dir, {} of String => String), env, code: code, restart: -> { })
      before = call(server, "GET", "/api/v1/setup")
      JSON.parse(before.body)["suggested"].raw.should be_nil
      cookie = session_cookie(call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json)).not_nil!
      status = call(server, "GET", "/api/v1/setup", cookie: cookie)
      JSON.parse(status.body)["suggested"].should eq(JSON.parse(%({"redis_url":"redis://redis:6379","database_url":"postgres://joobqui@postgres:5432/joobqui"})))
      status.body.should_not contain("secret")
      # Nothing to suggest for what the environment sets, or for a value of the wrong kind.
      locked = B::SetupServer.new(B::Store.new(dir, {} of String => String), env.merge({"DATABASE_URL" => database_url, "JOOBQUI_SETUP_SUGGEST_REDIS_URL" => "https://redis"}), code: code, restart: -> { })
      locked.suggested.should eq({redis_url: nil, database_url: nil})
      # Saving takes what the admin sent, not the suggestion.
      B::SetupServer.new(B::Store.new(dir, {} of String => String), env, code: code, restart: -> { })
        .connection_values(JSON.parse(%({"database_url":"postgres://other/x"})))["DATABASE_URL"].should eq("postgres://other/x")
    end
  end

  it "hides where it saves until the code was entered" do
    with_dir do |dir|
      server = B::SetupServer.new(B::Store.new(dir, {} of String => String), {"DATABASE_URL" => ""} of String => String, restart: -> { })
      status = JSON.parse(call(server, "GET", "/api/v1/setup").body)
      status["data_dir"].should eq("")
      status["locked"].as_a.should be_empty
    end
  end

  it "refuses to save where it cannot write" do
    with_dir do |dir|
      File.write(dir, "a file, not a directory")
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      server = B::SetupServer.new(B::Store.new(File.join(dir, "sub"), {} of String => String), {} of String => String, code: code, restart: -> { })
      cookie = session_cookie(call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json)).not_nil!
      response = call(server, "POST", "/api/v1/setup/complete", {redis: redis_values, database_url: database_url, public_url: "https://q.example"}.to_json, cookie: cookie)
      response.status_code.should eq(422)
      JSON.parse(response.body)["error"]["code"].should eq("data_dir_not_writable")
      File.delete(dir)
    end
  end

  it "saves once when two browsers finish at the same time, so the file and its key always match" do
    with_dir do |dir|
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      restarts = Atomic(Int32).new(0)
      store = B::Store.new(dir, {} of String => String)
      server = B::SetupServer.new(store, {} of String => String, code: code, restart: -> { restarts.add(1); nil })
      cookie = session_cookie(call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json)).not_nil!
      body = {redis: redis_values, database_url: database_url, public_url: "https://q.example"}.to_json
      done = ::Channel(Int32).new(4)
      4.times { spawn { done.send(call(server, "POST", "/api/v1/setup/complete", body, cookie: cookie).status_code) } }
      4.times.map { done.receive }.to_a.should eq([202, 202, 202, 202])
      store.load.not_nil!.config_version.should eq(1)
      sleep 600.milliseconds
      restarts.get.should eq(1)
    end
  end

  it "tells a container whose data directory is not a volume" do
    with_dir do |dir|
      Dir.mkdir_p(dir)
      info = File.join(dir, "mountinfo")
      File.write(info, "1 0 0:1 / / rw - overlay overlay rw\n2 1 0:2 / /proc rw - proc proc rw\n")
      server = B::SetupServer.new(B::Store.new("/data", {} of String => String), {} of String => String, restart: -> { })
      server.persistent?(info, container: true).should be_false
      File.write(info, "1 0 0:1 / / rw - overlay overlay rw\n3 1 8:1 / /data rw - ext4 /dev/sda1 rw\n")
      server.persistent?(info, container: true).should be_true
      server.persistent?(info, container: false).should be_true
      File.write(info, "1 0 0:1 / / rw - overlay overlay rw\n4 1 8:1 /var/lib/docker/volumes/#{"a" * 64}/_data /data rw - ext4 /dev/sda1 rw\n")
      server.persistent?(info, container: true).should be_false
      File.write(info, "1 0 0:1 / / rw - overlay overlay rw\n5 1 0:9 / /data rw - tmpfs tmpfs rw\n")
      server.persistent?(info, container: true).should be_false
      File.write(info, "1 0 0:1 / / rw - overlay overlay rw\n6 1 8:1 /var/lib/docker/volumes/joobq_data/_data /data rw - ext4 /dev/sda1 rw\n")
      server.persistent?(info, container: true).should be_true
    end
  end

  it "connects by device code before it saves, keeps the licence and key out of the environment, and reconnects keeping the rest" do
    with_dir do |dir|
      connector = FakeConnector.new([:pending, :slow_down, :approve])
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      store = B::Store.new(dir, {} of String => String)
      server = B::SetupServer.new(store, {} of String => String, code: code, restart: -> { }, connector: connector, license_required: true, pause: NO_PAUSE)
      cookie = session_cookie(call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json)).not_nil!
      body = {redis: redis_values, database_url: database_url, public_url: "https://q.example"}.to_json
      response = call(server, "POST", "/api/v1/setup/complete", body, cookie: cookie)
      response.status_code.should eq(422)
      JSON.parse(response.body)["error"]["code"].should eq("connect_required")

      # The code and the CSRF header first.
      call(server, "POST", "/api/v1/setup/connect", {public_url: "https://q.example"}.to_json).status_code.should eq(401)
      call(server, "POST", "/api/v1/setup/connect", {public_url: "https://q.example"}.to_json, cookie: cookie, csrf: false).status_code.should eq(403)
      call(server, "POST", "/api/v1/setup/connect", {public_url: "http://q.example"}.to_json, cookie: cookie).status_code.should eq(422)
      # Without the setup code the page learns nothing about a connect in progress.
      started = call(server, "POST", "/api/v1/setup/connect", {public_url: "https://q.example"}.to_json, cookie: cookie)
      started.status_code.should eq(200)
      shown = JSON.parse(started.body)["connect"]
      shown["user_code"].should eq("WDJB-MJHT")
      shown["verification_uri_complete"].should eq("https://portal.example/ui/connect?user_code=WDJB-MJHT")
      started.body.includes?(FakeConnector::DEVICE_CODE).should be_false
      JSON.parse(call(server, "GET", "/api/v1/setup").body)["connect"].raw.should be_nil
      connector.origin.should eq("https://q.example")
      connector.public_keys.size.should eq(1)

      connected = wait_for(server, cookie, "connected")
      connected["connected"]["tier"].should eq("team")
      connected["connected"]["organization_name"].should eq("Acme")
      connector.polls.should eq(3)
      # The licence and the installation key are kept at once: a wizard left half-way (or restarted) does not lose them.
      kept = store.load.not_nil!
      kept.license.should eq("jq_lic_fake")
      kept.installation_seed.should_not be_nil
      connector.public_keys.first.should eq(Base64.strict_encode(kept.installation_seed.not_nil!))
      restarted = B::SetupServer.new(store, {} of String => String, code: code, restart: -> { }, connector: connector, license_required: true)
      JSON.parse(call(restarted, "GET", "/api/v1/setup", cookie: cookie).body)["connected"]["tier"].should eq("team")

      call(server, "POST", "/api/v1/setup/complete", body, cookie: cookie).status_code.should eq(202)
      saved = store.load.not_nil!
      saved.license.should eq("jq_lic_fake")
      saved.installation_key.should eq(kept.installation_key)
      saved.values.values.any? { |value| value.includes?("jq_lic_") || value == kept.installation_key }.should be_false
      saved.values["JOOBQUI_PUBLIC_URL"].should eq("https://q.example")

      # Disconnected later: the saved settings stay, only the licence is asked for again; the key is reused.
      store.save(saved.values, nil)
      env = {} of String => String
      B.apply(store.load.not_nil!, env)
      again_connector = FakeConnector.new([:approve])
      again = B::SetupServer.new(store, env, code: code, restart: -> { }, connector: again_connector, license_required: true, pause: NO_PAUSE)
      call(again, "POST", "/api/v1/setup/connect", {public_url: "https://q.example"}.to_json, cookie: cookie).status_code.should eq(200)
      wait_for(again, cookie, "connected")
      again_connector.public_keys.should eq(connector.public_keys)
      call(again, "POST", "/api/v1/setup/complete", {redis: {} of String => String, public_url: "https://q.example"}.to_json, cookie: cookie).status_code.should eq(202)
      reconnected = store.load.not_nil!
      reconnected.license.should eq("jq_lic_fake")
      reconnected.installation_key.should eq(kept.installation_key)
      reconnected.values["SESSION_SECRET"].should eq(saved.values["SESSION_SECRET"])
      reconnected.values["DATABASE_URL"].should eq(database_url)
    end
  end

  it "shows a denied or expired code, and a new code replaces the old one" do
    with_dir do |dir|
      connector = FakeConnector.new([:denied])
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      store = B::Store.new(dir, {} of String => String)
      server = B::SetupServer.new(store, {} of String => String, code: code, restart: -> { }, connector: connector, license_required: true, pause: NO_PAUSE)
      cookie = session_cookie(call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json)).not_nil!
      call(server, "POST", "/api/v1/setup/connect", {public_url: "https://q.example"}.to_json, cookie: cookie)
      wait_for(server, cookie, "denied")
      store.load.should be_nil
      connector.script = [:expired]
      call(server, "POST", "/api/v1/setup/connect", {public_url: "https://q.example"}.to_json, cookie: cookie)
      wait_for(server, cookie, "expired")
      connector.script = [:refuse]
      call(server, "POST", "/api/v1/setup/connect", {public_url: "https://q.example"}.to_json, cookie: cookie)
      wait_for(server, cookie, "failed")["connect"]["error"].should eq("paid_license_required")
    end
  end

  it "shows why connecting could not start" do
    with_dir do |dir|
      connector = FakeConnector.new([:approve], refuse_authorize: "too_many_pending_requests")
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      server = B::SetupServer.new(B::Store.new(dir, {} of String => String), {} of String => String, code: code, restart: -> { }, connector: connector, license_required: true, enrollment_problem: "Connecting with JOOBQUI_ENROLLMENT_TOKEN failed: expired")
      cookie = session_cookie(call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json)).not_nil!
      refused = call(server, "POST", "/api/v1/setup/connect", {public_url: "https://q.example"}.to_json, cookie: cookie)
      JSON.parse(refused.body)["error"]["code"].should eq("too_many_pending_requests")
      JSON.parse(call(server, "GET", "/api/v1/setup", cookie: cookie).body)["enrollment_error"].as_s.should contain("JOOBQUI_ENROLLMENT_TOKEN")
      JSON.parse(call(server, "GET", "/api/v1/setup").body)["enrollment_error"].raw.should be_nil
    end
  end

  it "no longer answers the old redirect connect" do
    with_dir do |dir|
      server = B::SetupServer.new(B::Store.new(dir, {} of String => String), {} of String => String, restart: -> { }, connector: FakeConnector.new([:approve]), license_required: true)
      call(server, "GET", "/api/v1/setup/connect?public_url=https%3A%2F%2Fq.example").status_code.should eq(405)
      call(server, "GET", "/api/v1/license/connect/callback?code=x&state=y").status_code.should eq(503)
    end
  end
end

describe JoobQUI::Bootstrap::Enrollment do
  it "connects with a token unattended: saves the licence, the installation key, the secrets and the address" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      connector = FakeConnector.new([:approve])
      env = {"DATABASE_URL" => "postgres://db/x"}
      document = B::Enrollment.enroll(store, connector, "jq_enroll_token", "https://q.example", "Edge", env)
      document.license.should eq("jq_lic_fake")
      document.installation_seed.should_not be_nil
      document.values["SESSION_SECRET"].size.should eq(64)
      document.values["JOOBQUI_PUBLIC_URL"].should eq("https://q.example")
      document.values.has_key?("DATABASE_URL").should be_false
      connector.tokens.should eq(["jq_enroll_token"])
      connector.public_keys.should eq([Base64.strict_encode(document.installation_seed.not_nil!)])
      # With the connections in the environment and a licence saved, there is no wizard.
      B.setup_required?(document, [] of String, env, license_required: true).should be_false
      # Another process sharing the volume finds the licence and does not spend the token again.
      B::Enrollment.enroll(store, connector, "jq_enroll_token", "https://q.example", "Edge", env).license.should eq("jq_lic_fake")
      connector.tokens.size.should eq(1)
    end
  end

  it "passes the portal's refusal on and saves nothing" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      expect_raises(B::Connector::Refused, "refused") do
        B::Enrollment.enroll(store, FakeConnector.new([:approve], refuse_enroll: "invalid_enrollment_token"), "jq_enroll_bad", "https://q.example", "", {} of String => String)
      end
      store.load.should be_nil
    end
  end

  it "connects from the command line: prints the code and the link, waits, saves" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      printed, err = IO::Memory.new, IO::Memory.new
      connector = FakeConnector.new([:pending, :approve])
      B::Enrollment.connect_command(["--url", "https://q.example"], store, connector, {} of String => String, printed, err, NO_PAUSE).should eq(0)
      printed.to_s.should contain("WDJB-MJHT")
      printed.to_s.should contain("https://portal.example/ui/connect?user_code=WDJB-MJHT")
      printed.to_s.should contain("Acme")
      printed.to_s.includes?(FakeConnector::DEVICE_CODE).should be_false
      store.load.not_nil!.license.should eq("jq_lic_fake")
      # Connected: again only with --reconnect.
      B::Enrollment.connect_command(["--url", "https://q.example"], store, connector, {} of String => String, printed, err, NO_PAUSE).should eq(1)
      err.to_s.should contain("--reconnect")
      denied = FakeConnector.new([:denied])
      B::Enrollment.connect_command(["--reconnect"], store, denied, {"JOOBQUI_PUBLIC_URL" => "https://q.example"}, printed, err, NO_PAUSE).should eq(1)
      err.to_s.should contain("denied")
      B::Enrollment.connect_command([] of String, B::Store.new(File.join(dir, "other"), {} of String => String), connector, {} of String => String, printed, err, NO_PAUSE).should eq(2)
    end
  end

  it "disconnects only with --yes, tells the portal with the saved credentials, then forgets the licence" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      seed = Bytes.new(32, 4_u8)
      store.save({"A" => "1"}, "jq_lic_fake", Base64.strict_encode(seed))
      connector = FakeConnector.new([:approve])
      printed, err = IO::Memory.new, IO::Memory.new
      B::Enrollment.disconnect_command([] of String, store, connector, printed, err).should eq(2)
      connector.disconnected.should be_empty
      connector.refuse_disconnect = "license_service_unavailable"
      B::Enrollment.disconnect_command(["--yes"], store, connector, printed, err).should eq(1)
      store.load.not_nil!.license.should eq("jq_lic_fake")
      connector.refuse_disconnect = nil
      B::Enrollment.disconnect_command(["--yes"], store, connector, printed, err).should eq(0)
      connector.disconnected.should eq([{"jq_lic_fake", seed}])
      kept = store.load.not_nil!
      kept.license.should be_nil
      kept.values["A"].should eq("1")
      B::Enrollment.disconnect_command(["--yes"], store, connector, printed, err).should eq(1)
    end
  end

  it "forgets the licence with --force when the portal no longer knows the credentials, and says so" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      store.save({"A" => "1"}, "jq_lic_fake")
      connector = FakeConnector.new([:approve])
      connector.refuse_disconnect = "unauthorized"
      connector.refuse_status = 401
      printed, err = IO::Memory.new, IO::Memory.new
      B::Enrollment.disconnect_command(["--yes"], store, connector, printed, err).should eq(1)
      err.to_s.should contain("--force")
      store.load.not_nil!.license.should eq("jq_lic_fake")
      B::Enrollment.disconnect_command(["--yes", "--force"], store, connector, printed, err).should eq(0)
      printed.to_s.should contain("removed from this server anyway")
      store.load.not_nil!.license.should be_nil
      # A clock the portal finds off is fixed on this host: --force is not suggested for it.
      store.save({"A" => "1"}, "jq_lic_fake")
      connector.refuse_disconnect = "signature_clock_skew"
      skewed = IO::Memory.new
      B::Enrollment.disconnect_command(["--yes"], store, connector, printed, skewed).should eq(1)
      skewed.to_s.should contain("signature_clock_skew")
      skewed.to_s.should_not contain("--force")
      # ... and --force does not remove the licence for it either.
      forced = IO::Memory.new
      B::Enrollment.disconnect_command(["--yes", "--force"], store, connector, printed, forced).should eq(1)
      forced.to_s.should contain("signature_clock_skew")
      store.load.not_nil!.license.should eq("jq_lic_fake")
      expect_raises(B::Connector::Refused) { B::Enrollment.disconnect(store, connector, force: true) }
      store.load.not_nil!.license.should eq("jq_lic_fake")
      # A portal that cannot be reached is not a reason to forget the licence, even with --force.
      store.save({"A" => "1"}, "jq_lic_fake")
      connector.refuse_disconnect = "license_service_unavailable"
      connector.refuse_status = nil
      B::Enrollment.disconnect_command(["--yes", "--force"], store, connector, printed, err).should eq(1)
      store.load.not_nil!.license.should eq("jq_lic_fake")
    end
  end

  it "makes the instance id under the data directory's lock, so replicas starting together agree" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      store.save({"A" => "1"}, "jq_lic_x")
      File.write(store.path, store.seal(B::Document.new({"A" => "1"}, 2_i64, "jq_lic_x"), store.read_key.not_nil!))
      holder = Process.new("flock", [File.join(dir, B::Store::LOCK_FILE), "sleep", "1.5"])
      sleep 0.3.seconds
      started = Time.instant
      store.ensure_instance_id.not_nil!.instance_id.should_not be_nil
      (Time.instant - started).should be > 0.8.seconds
      holder.wait
    end
  end

  it "gives the installation one stable id, kept by every later save, and gives an older file one" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      first = store.save({"A" => "1"}, "jq_lic_x")
      id = first.instance_id.not_nil!
      UUID.parse?(id).should_not be_nil
      store.save({"A" => "2"}, nil).instance_id.should eq(id)
      # A file written by an older version has none: one is made once.
      File.write(store.path, store.seal(B::Document.new({"A" => "3"}, 7_i64, "jq_lic_x"), store.read_key.not_nil!))
      store.load.not_nil!.instance_id.should be_nil
      made = store.ensure_instance_id.not_nil!.instance_id.not_nil!
      store.ensure_instance_id.not_nil!.instance_id.should eq(made)
      store.load.not_nil!.license.should eq("jq_lic_x")
    end
  end

  it "stops a replaced connect at once instead of after its poll interval" do
    authorization = B::Connector::Authorization.new(FakeConnector::DEVICE_CODE, "WDJB-MJHT", "https://p/ui/connect", "https://p/ui/connect?user_code=WDJB-MJHT", 600, 60)
    session = B::DeviceSession.new(FakeConnector.new([:pending]), authorization, "https://q.example", Bytes.new(32))
    done = Channel(Time::Span).new(1)
    started = Time.instant
    spawn { session.run { }; done.send(Time.instant - started) }
    Fiber.yield
    session.cancel
    select
    when elapsed = done.receive
      elapsed.should be < 5.seconds
      session.status.should eq("cancelled")
    when timeout(10.seconds)
      fail "the session kept waiting after it was cancelled"
    end
  end

  it "keeps the installation key when a later save does not give one" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      store.save({"A" => "1"}, "jq_lic_x", Base64.strict_encode(Bytes.new(32, 9_u8)))
      store.save({"A" => "2"}, nil)
      store.load.not_nil!.installation_seed.should eq(Bytes.new(32, 9_u8))
    end
  end
end

class FakeConnector < JoobQUI::Bootstrap::Connector
  DEVICE_CODE = "device-code-#{"d" * 32}"

  property script : Array(Symbol)
  getter polls = 0
  getter origin : String? = nil
  getter public_keys = [] of String
  getter tokens = [] of String

  def initialize(@script : Array(Symbol), @refuse_authorize : String? = nil, @refuse_enroll : String? = nil)
  end

  def public_key(seed : Bytes) : String
    Base64.strict_encode(seed)
  end

  def authorize(origin : String, name : String, public_key : String) : Authorization
    if refusal = @refuse_authorize
      raise Refused.new(refusal, "refused")
    end
    @origin = origin
    @public_keys << public_key
    Authorization.new(DEVICE_CODE, "WDJB-MJHT", "https://portal.example/ui/connect", "https://portal.example/ui/connect?user_code=WDJB-MJHT", 600, 5)
  end

  def poll(device_code : String, origin : String) : Connected?
    raise "wrong device code" unless device_code == DEVICE_CODE
    @polls += 1
    case @script.shift? || :pending
    when :approve   then Connected.new("jq_lic_fake", UUID.random.to_s, "team", origin, "Acme")
    when :slow_down then raise Refused.new("slow_down", "slow down")
    when :denied    then raise Refused.new("access_denied", "denied")
    when :expired   then raise Refused.new("expired_token", "expired")
    when :refuse    then raise Refused.new("paid_license_required", "refused")
    else                 nil
    end
  end

  def enroll(token : String, origin : String, name : String, public_key : String) : Connected
    if refusal = @refuse_enroll
      raise Refused.new(refusal, "refused")
    end
    @tokens << token
    @public_keys << public_key
    Connected.new("jq_lic_fake", UUID.random.to_s, "team", origin, "Acme")
  end

  def describe(license_key : String) : Connected?
    license_key == "jq_lic_fake" ? Connected.new(license_key, "org", "team", "https://q.example") : nil
  end

  getter disconnected = [] of {String, Bytes?}
  property refuse_disconnect : String? = nil
  property refuse_status : Int32? = nil

  def disconnect(license_key : String, seed : Bytes?) : Nil
    if refusal = @refuse_disconnect
      raise Refused.new(refusal, "refused", @refuse_status)
    end
    @disconnected << {license_key, seed}
  end
end
