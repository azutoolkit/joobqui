require "spec"
require "file_utils"
require "./support/tls_redis"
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

# A bootstrap file as a server before 0.9.0 wrote it: the document's JSON sealed the same way, with the fields that
# release kept beside the values (the licence, the installation key and id).
private def write_old_file(store : B::Store, values : Hash(String, String), config_version : Int64) : Nil
  old = {version: 1, config_version: config_version, values: values, license: "jq_lic_header.payload.signature.#{"a" * 64}",
         installation_key: Base64.strict_encode(Bytes.new(32, 7_u8)), instance_id: "5b0c6f0e-2a53-4f0b-9f5e-0d3f6b6f8a11"}.to_json
  key = Random::Secure.random_bytes(32)
  Dir.mkdir_p(store.dir)
  File.write(File.join(store.dir, B::Store::KEY_FILE), Base64.strict_encode(key))
  cipher = OpenSSL::Cipher.new("aes-256-gcm")
  cipher.encrypt
  cipher.key = key
  iv = Random::Secure.random_bytes(12)
  cipher.iv = iv
  sealed = IO::Memory.new
  sealed.write(cipher.update("#{B::Store::BINDING}\0#{old}"))
  sealed.write(cipher.final)
  File.write(store.path, {v: 1, iv: Base64.strict_encode(iv), tag: Base64.strict_encode(cipher.gcm_tag), data: Base64.strict_encode(sealed.to_slice)}.to_json)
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

  it "runs the wizard only for the web process with nothing saved and no PostgreSQL configured" do
    empty = {} of String => String
    none = [] of String
    B.setup_required?(nil, none, empty).should be_true
    B.setup_required?(nil, ["--worker"], empty).should be_false
    B.setup_required?(nil, ["accounts:create"], empty).should be_false
    B.setup_required?(nil, none, {"DATABASE_URL" => "postgres://x/y"}).should be_false
    # A Redis address alone is not enough: the accounts live in PostgreSQL, so the page asks for it (and shows the
    # Redis address as set by the environment).
    B.setup_required?(nil, none, {"REDIS_HOST" => "redis"}).should be_true
    B.setup_required?(nil, none, {"REDIS_URL" => "redis://redis"}).should be_true
    B.setup_required?(B::Document.new({"REDIS_URL" => "redis://redis"}), none, empty).should be_true
    B.setup_required?(nil, none, {"REDIS_URL" => "redis://redis", "DATABASE_URL" => "postgres://x/y"}).should be_false
    B.setup_required?(nil, none, {"JOOBQUI_SETUP" => "off"}).should be_false
    B.setup_required?(B::Document.new({"DATABASE_URL" => "postgres://x/y"}), none, empty).should be_false
    # An empty variable (compose's ${NAME:-}) is not a setting.
    B.setup_required?(nil, none, {"DATABASE_URL" => "", "REDIS_HOST" => " "}).should be_true
    # A file that says nothing about PostgreSQL or Redis (only the address, say) is not a configuration yet.
    B.setup_required?(B::Document.new({"JOOBQUI_PUBLIC_URL" => "https://q.example"}), none, empty).should be_true
  end

  it "never runs the wizard for a licence: a configured server starts, whatever licence settings it has or lacks" do
    none = [] of String
    configured = {"DATABASE_URL" => "postgres://x/y"}
    B.setup_required?(nil, none, configured).should be_false
    B.setup_required?(B::Document.new({"DATABASE_URL" => "postgres://x/y"}), none, {} of String => String).should be_false
    B.setup_required?(nil, none, configured.merge({"JOOBQUI_ENROLLMENT_TOKEN" => "jq_enroll_x", "JOOBQ_PRO_LICENSE" => "a-key"})).should be_false
    # Those variables are not a configuration either.
    B.setup_required?(nil, none, {"JOOBQUI_ENROLLMENT_TOKEN" => "jq_enroll_x", "JOOBQ_PRO_LICENSE" => "a-key"}).should be_true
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

  # A file that holds no secrets (an address saved without them), on a server with the connections in the environment:
  # the page is not shown, and the start used to stop on the missing SESSION_SECRET.
  it "generates the secrets of a server whose file was saved without them, once, keeping what was saved" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      store.save({"JOOBQUI_PUBLIC_URL" => "https://q.example"})
      env = {"DATABASE_URL" => "postgres://from-env/q", "REDIS_HOST" => "redis"}
      B.complete_secrets(store, env).sort.should eq(B::GENERATED.sort)
      B::GENERATED.each { |name| env[name]?.should_not be_nil }
      saved = store.load.not_nil!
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
      store.save({"SESSION_SECRET" => "made-by-the-first-instance", "JOOBQUI_SECRETS_KEY" => "k"})
      env = {} of String => String # this instance read the file before the first one saved
      B.complete_secrets(store, env).sort.should eq(["JOOBQUI_SECRETS_KEY", "SESSION_SECRET"])
      env["SESSION_SECRET"].should eq("made-by-the-first-instance")
      store.load.not_nil!.config_version.should eq(1)
    end
  end

  # Connections in the environment only (DATABASE_URL, no setup page) and no SESSION_SECRET: the start used to stop on
  # the missing secret. The file is made, with the generated secrets only.
  it "generates the secrets of a server configured by its environment alone, making the file" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      env = {"DATABASE_URL" => "postgres://from-env/q", "REDIS_URL" => "redis://redis"}
      B.complete_secrets(store, env).sort.should eq(B::GENERATED.sort)
      saved = store.load.not_nil!
      saved.values.keys.sort.should eq(B::GENERATED.sort) # the environment's connections stay the environment's
      saved.values["SESSION_SECRET"].should eq(env["SESSION_SECRET"])

      # The next start reads them from the file and makes no new ones.
      again = {"DATABASE_URL" => "postgres://from-env/q"}
      B.apply(saved, again)
      B.complete_secrets(store, again).should be_empty
      again["SESSION_SECRET"].should eq(env["SESSION_SECRET"])
    end
  end

  it "refuses to make the secrets in a directory it cannot write" do
    with_dir do |dir|
      Dir.mkdir_p(dir)
      File.write(File.join(dir, "file"), "") # a data directory under a file can never be made
      store = B::Store.new(File.join(dir, "file", "data"), {} of String => String)
      expect_raises(B::Invalid, /not writable/) { B.complete_secrets(store, {"DATABASE_URL" => "postgres://x/y"}) }
    end
  end

  it "generates nothing for a server that has its SESSION_SECRET" do
    with_dir do |dir|
      store = B::Store.new(dir, {} of String => String)
      B.complete_secrets(store, {"SESSION_SECRET" => "the-operators-own"}).should be_empty
      store.exists?.should be_false
      store.save({"JOOBQUI_PUBLIC_URL" => "https://q.example"})
      env = {"SESSION_SECRET" => "the-operators-own"}
      B.complete_secrets(store, env).should be_empty
      env.has_key?("JOOBQUI_PAYLOAD_KEYS").should be_false # no new key that would stop opening what an existing one sealed
      store.load.not_nil!.values.has_key?("SESSION_SECRET").should be_false
    end
  end

  describe "a file written before 0.9.0" do
    old_values = {"DATABASE_URL" => "postgres://u:secret@db/q", "REDIS_URL" => "redis://redis:6379", "JOOBQUI_PUBLIC_URL" => "https://q.example",
                  "SESSION_SECRET" => "s" * 64}

    it "still opens: its values are read, and its licence, installation key and id are ignored" do
      with_dir do |dir|
        store = B::Store.new(dir, {} of String => String)
        write_old_file(store, old_values, 7_i64)
        document = store.load.not_nil!
        document.values.should eq(old_values)
        document.config_version.should eq(7)
        document.to_json.should_not contain("jq_lic_")
        JSON.parse(document.to_json).as_h.keys.sort.should eq(%w[config_version values version])
      end
    end

    it "starts the server without the wizard, filling the environment as before" do
      with_dir do |dir|
        store = B::Store.new(dir, {} of String => String)
        write_old_file(store, old_values, 7_i64)
        document = store.load.not_nil!
        B.setup_required?(document, [] of String, {} of String => String).should be_false
        env = {} of String => String
        B.apply(document, env).sort.should eq(old_values.keys.sort)
        env.should eq(old_values)
        B.complete_secrets(store, env).should be_empty # it has its SESSION_SECRET: no new key
        store.load.not_nil!.config_version.should eq(7)
      end
    end

    it "is written without the old fields by the next save, at the next version" do
      with_dir do |dir|
        store = B::Store.new(dir, {} of String => String)
        write_old_file(store, old_values, 7_i64)
        saved = store.save(old_values.merge({"REDIS_URL" => "redis://other:6379"}))
        saved.config_version.should eq(8)
        again = store.load.not_nil!
        again.values["REDIS_URL"].should eq("redis://other:6379")
        again.values["DATABASE_URL"].should eq(old_values["DATABASE_URL"])
        # What is on disk now, opened by hand: nothing of the licence is left in it.
        json = JSON.parse(File.read(store.path))
        cipher = OpenSSL::Cipher.new("aes-256-gcm")
        cipher.decrypt
        cipher.key = store.read_key.not_nil!
        cipher.iv = Base64.decode(json["iv"].as_s)
        cipher.gcm_tag = Base64.decode(json["tag"].as_s)
        plain = IO::Memory.new
        plain.write(cipher.update(Base64.decode(json["data"].as_s)))
        plain.write(cipher.final)
        body = JSON.parse(plain.to_s.lchop("#{B::Store::BINDING}\0"))
        body.as_h.keys.sort.should eq(%w[config_version values version])
        plain.to_s.should_not contain("jq_lic_")
      end
    end

    it "holding only a licence and an address (connected, never finished) asks for the connections like a new server" do
      with_dir do |dir|
        store = B::Store.new(dir, {} of String => String)
        write_old_file(store, {"JOOBQUI_PUBLIC_URL" => "https://q.example"}, 1_i64)
        B.setup_required?(store.load, [] of String, {} of String => String).should be_true
        B.setup_required?(store.load, [] of String, {"DATABASE_URL" => "postgres://x/y"}).should be_false
      end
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

  it "accepts a local http address only where the build allows it, and https everywhere" do
    with_dir do |dir|
      Dir.mkdir_p(dir) # each store below is a new directory in it
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      complete = ->(dev_origins : Bool, public_url : String) do
        store = B::Store.new(File.join(dir, Random::Secure.hex(4)), {} of String => String)
        server = B::SetupServer.new(store, {} of String => String, code: code, restart: -> { }, dev_origins: dev_origins)
        cookie = session_cookie(call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json)).not_nil!
        response = call(server, "POST", "/api/v1/setup/complete", {redis: redis_values, database_url: database_url, public_url: public_url}.to_json, cookie: cookie)
        {response.status_code, response.status_code == 422 ? JSON.parse(response.body)["error"]["details"].as_h.keys : store.load.not_nil!.values["JOOBQUI_PUBLIC_URL"]?}
      end

      # A release build (dev_origins false): https only.
      complete.call(false, "http://localhost:4000").should eq({422, ["public_url"]})
      complete.call(false, "http://127.0.0.1:4000").should eq({422, ["public_url"]})
      complete.call(false, "https://localhost:4443/").should eq({202, "https://localhost:4443"})
      # Any other build also takes http for this machine, and for nothing else.
      complete.call(true, "http://localhost:4000").should eq({202, "http://localhost:4000"})
      complete.call(true, "http://[::1]:4000").should eq({202, "http://[::1]:4000"})
      complete.call(true, "http://q.example").should eq({422, ["public_url"]})
      complete.call(true, "https://q.example").should eq({202, "https://q.example"})
    end
  end

  it "always asks for the public address, and saves the one it is sent" do
    with_dir do |dir|
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      store = B::Store.new(dir, {} of String => String)
      server = B::SetupServer.new(store, {} of String => String, code: code, restart: -> { })
      cookie = session_cookie(call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json)).not_nil!
      missing = call(server, "POST", "/api/v1/setup/complete", {redis: redis_values, database_url: database_url}.to_json, cookie: cookie)
      missing.status_code.should eq(422)
      error = JSON.parse(missing.body)["error"]
      {error["code"].as_s, error["details"].as_h.keys}.should eq({"setup_invalid", ["public_url"]})
      store.exists?.should be_false

      # The environment's address wins and is not saved; it is shown locked.
      Dir.mkdir_p(dir) # the refused save above made no directory
      env = {"JOOBQUI_PUBLIC_URL" => "https://from-env.example"}
      locked_store = B::Store.new(File.join(dir, "locked"), env)
      locked = B::SetupServer.new(locked_store, env, code: code, restart: -> { })
      JSON.parse(call(locked, "GET", "/api/v1/setup", cookie: cookie).body)["locked"].as_a.map(&.as_s).should eq(["JOOBQUI_PUBLIC_URL"])
      call(locked, "POST", "/api/v1/setup/complete", {redis: redis_values, database_url: database_url}.to_json, cookie: cookie).status_code.should eq(202)
      locked_store.load.not_nil!.values.has_key?("JOOBQUI_PUBLIC_URL").should be_false
    end
  end

  it "has no connect or trial step: the status says nothing of a licence, and those routes are not setup steps" do
    with_dir do |dir|
      code = B::SetupCode.new("ABCD-EFGH-JKLM")
      store = B::Store.new(dir, {} of String => String)
      server = B::SetupServer.new(store, {} of String => String, code: code, restart: -> { })
      fields = %w[code_verified data_dir data_dir_persistent data_dir_writable locked setup_required suggested]
      JSON.parse(call(server, "GET", "/api/v1/setup").body).as_h.keys.sort.should eq(fields)
      cookie = session_cookie(call(server, "POST", "/api/v1/setup/code", {code: "ABCD-EFGH-JKLM"}.to_json)).not_nil!
      JSON.parse(call(server, "GET", "/api/v1/setup", cookie: cookie).body).as_h.keys.sort.should eq(fields)

      {"/api/v1/setup/connect" => {public_url: "https://q.example"}.to_json, "/api/v1/setup/trial" => {key: "a-trial-key"}.to_json}.each do |path, body|
        gone = call(server, "POST", path, body, cookie: cookie)
        {path, gone.status_code, JSON.parse(gone.body)["error"]["code"].as_s}.should eq({path, 404, "not_found"})
        call(server, "POST", path, body).status_code.should eq(404) # the same without the setup code: nothing to protect
        call(server, "GET", path).status_code.should eq(405)
      end
      call(server, "GET", "/api/v1/license/connect/callback?code=x&state=y").status_code.should eq(503)
      JSON.parse(call(server, "GET", "/api/v1/license").body)["error"]["code"].should eq("setup_required")
      store.exists?.should be_false

      # The connections alone finish the setup: no licence, no key, nothing else to enter.
      call(server, "POST", "/api/v1/setup/complete", {redis: redis_values, database_url: database_url, public_url: "https://q.example"}.to_json, cookie: cookie).status_code.should eq(202)
      B.setup_required?(store.load, [] of String, {} of String => String).should be_false
    end
  end
end
