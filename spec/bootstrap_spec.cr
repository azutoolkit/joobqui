require "spec"
require "file_utils"
require "../src/services/bootstrap/setup_server"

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

# The cookie a connect start sets on the browser, as that browser sends it back with the portal's callback.
private def connect_cookie(response : HTTP::Client::Response) : String
  "#{B::SetupServer::CONNECT_COOKIE}=#{response.cookies[B::SetupServer::CONNECT_COOKIE].value}"
end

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

  it "connects with JoobQ before it saves, keeps the licence out of the environment, and reconnects keeping the rest" do
    with_dir do |dir|
      connector = FakeConnector.new
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      store = B::Store.new(dir, {} of String => String)
      server = B::SetupServer.new(store, {} of String => String, code: code, restart: -> { }, connector: connector, license_required: true)
      cookie = session_cookie(call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json)).not_nil!
      body = {redis: redis_values, database_url: database_url, public_url: "https://q.example"}.to_json
      response = call(server, "POST", "/api/v1/setup/complete", body, cookie: cookie)
      response.status_code.should eq(422)
      JSON.parse(response.body)["error"]["code"].should eq("connect_required")

      call(server, "GET", "/api/v1/setup/connect?public_url=https%3A%2F%2Fq.example").status_code.should eq(401)
      started = call(server, "GET", "/api/v1/setup/connect?public_url=https%3A%2F%2Fq.example", cookie: cookie)
      started.status_code.should eq(303)
      started.headers["Location"].should start_with("https://portal.example/ui/connect?")
      state = URI.parse(started.headers["Location"]).query_params["state"]

      browser = connect_cookie(started)
      # A state this process did not make, and a refused code, send the browser back with a reason.
      call(server, "GET", "/api/v1/license/connect/callback?code=x&state=#{"z" * 43}", browser: browser).headers["Location"].should eq("/ui/setup?connect_error=invalid_login_state")
      # The right state from a browser that did not start the connect (it was copied, or the code was sent elsewhere)
      # is refused, and the admin's own attempt still works.
      call(server, "GET", "/api/v1/license/connect/callback?code=good&state=#{state}").headers["Location"].should eq("/ui/setup?connect_error=invalid_login_state")
      call(server, "GET", "/api/v1/license/connect/callback?code=good&state=#{state}", browser: "#{B::SetupServer::CONNECT_COOKIE}=#{"x" * 43}").headers["Location"].should eq("/ui/setup?connect_error=invalid_login_state")
      connector.verifier_seen.should be_nil
      back = call(server, "GET", "/api/v1/license/connect/callback?code=good&state=#{state}", browser: browser)
      back.headers["Location"].should eq("/ui/setup")
      connector.verifier_seen.should eq(connector.verifier)
      # The state works once.
      call(server, "GET", "/api/v1/license/connect/callback?code=good&state=#{state}", browser: browser).headers["Location"].should eq("/ui/setup?connect_error=invalid_login_state")
      JSON.parse(call(server, "GET", "/api/v1/setup", cookie: cookie).body)["connected"]["tier"].should eq("team")
      # The licence is kept at once: a wizard left half-way (or restarted) does not lose it.
      store.load.not_nil!.license.should eq("jq_lic_fake")
      restarted = B::SetupServer.new(store, {} of String => String, code: code, restart: -> { }, connector: connector, license_required: true)
      JSON.parse(call(restarted, "GET", "/api/v1/setup", cookie: cookie).body)["connected"]["tier"].should eq("team")

      call(server, "POST", "/api/v1/setup/complete", body, cookie: cookie).status_code.should eq(202)
      saved = store.load.not_nil!
      saved.license.should eq("jq_lic_fake")
      saved.values.values.any?(&.includes?("jq_lic_")).should be_false
      saved.values["JOOBQUI_PUBLIC_URL"].should eq("https://q.example")

      # Disconnected later: the saved settings stay, only the licence is asked for again.
      store.save(saved.values, nil)
      env = {} of String => String
      B.apply(store.load.not_nil!, env)
      again = B::SetupServer.new(store, env, code: code, restart: -> { }, connector: connector, license_required: true)
      started = call(again, "GET", "/api/v1/setup/connect?public_url=https%3A%2F%2Fq.example", cookie: cookie)
      call(again, "GET", "/api/v1/license/connect/callback?code=good&state=#{URI.parse(started.headers["Location"]).query_params["state"]}", browser: connect_cookie(started))
      call(again, "POST", "/api/v1/setup/complete", {redis: {} of String => String, public_url: "https://q.example"}.to_json, cookie: cookie).status_code.should eq(202)
      reconnected = store.load.not_nil!
      reconnected.license.should eq("jq_lic_fake")
      reconnected.values["SESSION_SECRET"].should eq(saved.values["SESSION_SECRET"])
      reconnected.values["DATABASE_URL"].should eq(database_url)
    end
  end

  it "shows why connecting failed" do
    with_dir do |dir|
      connector = FakeConnector.new(refuse: "paid_license_required")
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      server = B::SetupServer.new(B::Store.new(dir, {} of String => String), {} of String => String, code: code, restart: -> { }, connector: connector, license_required: true)
      cookie = session_cookie(call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json)).not_nil!
      started = call(server, "GET", "/api/v1/setup/connect?public_url=https%3A%2F%2Fq.example", cookie: cookie)
      state = URI.parse(started.headers["Location"]).query_params["state"]
      call(server, "GET", "/api/v1/license/connect/callback?code=good&state=#{state}", browser: connect_cookie(started)).headers["Location"].should eq("/ui/setup?connect_error=paid_license_required")
    end
  end
end

class FakeConnector < JoobQUI::Bootstrap::Connector
  getter verifier : String = Random::Secure.urlsafe_base64(48)
  getter verifier_seen : String? = nil

  def initialize(@refuse : String? = nil)
  end

  def start(origin : String, name : String) : Started
    state = Random::Secure.urlsafe_base64(32, padding: false)
    Started.new("https://portal.example/ui/connect?#{URI::Params{"origin" => origin, "state" => state}}", state, @verifier)
  end

  def describe(license_key : String) : Connected?
    license_key == "jq_lic_fake" ? Connected.new(license_key, "org", "team", "https://q.example") : nil
  end

  def finish(code : String, verifier : String, origin : String) : Connected
    @verifier_seen = verifier
    if refusal = @refuse
      raise Refused.new(refusal, "refused")
    end
    Connected.new("jq_lic_fake", UUID.random.to_s, "team", origin)
  end
end
