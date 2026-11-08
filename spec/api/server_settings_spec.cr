require "./access_support"

# The Settings page and the Licence card of the self-hosted server (`Resources::ServerSettings`, `Settings::Admin`), on a
# temporary data directory, an in-memory settings table and a fake portal.
module SettingsSpec
  alias Admin = JoobQUI::Settings::Admin
  alias Result = JoobQUI::Bootstrap::ConnectionCheck::Result

  SEALER     = JoobQUI::Settings::BoxSealer.new(JoobQUI::Api::Notifications::SecretBox.new("settings-spec-key"))
  DB_URL     = "postgres://app:pg-very-secret@db.internal:5432/joobqui"
  SMTP_PASS  = "smtp-very-secret"
  OLD_KEY    = "jq_lic_old"
  INSTALLKEY = Base64.strict_encode(Bytes.new(32, 7_u8))

  class Portal < JoobQUI::Bootstrap::Connector
    property approve = true
    property refuse_disconnect : {String, Int32?}? = nil
    getter disconnected = [] of String
    getter authorized = [] of String

    def public_key(seed : Bytes) : String
      "pk"
    end

    def authorize(origin : String, name : String, public_key : String) : Authorization
      @authorized << origin
      Authorization.new("device-secret", "ABCD-EFGH", "https://portal.example/ui/connect", "https://portal.example/ui/connect?code=ABCD-EFGH", 600, 1)
    end

    def poll(device_code : String, origin : String) : Connected?
      @approve ? Connected.new("jq_lic_new", "org-1", "team", origin, "Acme") : nil
    end

    def enroll(token : String, origin : String, name : String, public_key : String) : Connected
      raise Refused.new("invalid_enrollment_token", "no")
    end

    def describe(license_key : String) : Connected?
      Connected.new(license_key, "org-1", "team", "https://q.example")
    end

    def disconnect(license_key : String, seed : Bytes?) : Nil
      if refused = @refuse_disconnect
        raise Refused.new(refused[0], "The portal refused.", refused[1])
      end
      @disconnected << license_key
    end
  end

  class Probe
    property redis_ok = true
    property postgres_ok = true
    getter redis = [] of Hash(String, String)
    getter postgres = [] of String
    getter mails = [] of {Hash(String, String), String}
    property notified = 0
    property restarted = 0
  end

  record Built, server : JoobQUI::Api::Server, admin : Admin, store : JoobQUI::Settings::MemoryStore,
    bootstrap : JoobQUI::Bootstrap::Store, portal : Portal, probe : Probe

  def self.build(env = {} of String => String, operator = Set(String).new, started = {} of String => String?,
                 license : String? = OLD_KEY, file = {"DATABASE_URL" => DB_URL, "REDIS_HOST" => "redis.internal", "JOOBQUI_PUBLIC_URL" => "https://q.example"}) : Built
    # What the process started with: the file's values (as the bootstrap step put them in its environment), then *started*.
    started = file.transform_values(&.as(String?)).merge(started)
    dir = File.tempname("joobqui-settings-spec")
    bootstrap = JoobQUI::Bootstrap::Store.new(dir, {} of String => String)
    bootstrap.save(file, license, INSTALLKEY)
    store = JoobQUI::Settings::MemoryStore.new
    portal = Portal.new
    probe = Probe.new
    admin = Admin.new(bootstrap, store, SEALER, env: env, operator: operator, started: started, started_license: license,
      connector: portal,
      runtime: -> { JoobQUI::Settings::Runtime.new("active", true, "team", Time.unix(1_800_000_000)).as(JoobQUI::Settings::Runtime?) },
      notify: -> { probe.notified += 1; nil },
      restart: -> { probe.restarted += 1; nil },
      redis_check: ->(values : Hash(String, String)) { probe.redis << values; Result.new(probe.redis_ok, probe.redis_ok ? "Connected to Redis 7.4." : "Redis: connection refused") },
      postgres_check: ->(url : String) { probe.postgres << url; Result.new(probe.postgres_ok, probe.postgres_ok ? "Connected to PostgreSQL 16." : "PostgreSQL: password authentication failed") },
      smtp_check: ->(values : Hash(String, String), to : String) { probe.mails << {values, to}; Result.new(true, "Sent a test message to #{to}.") },
      pause: ->(_span : Time::Span) { sleep 5.milliseconds })
    Built.new(AccessSpec.server(settings: admin), admin, store, bootstrap, portal, probe)
  end

  def self.admin : Hash(String, String)
    AccessSpec.login(JoobQUI::Api::Role::Admin)
  end

  def self.item(reply : ApiSpec::Reply, name : String) : JSON::Any
    reply["items"].as_a.find { |entry| entry["name"].as_s == name } || raise "no #{name} in the list"
  end

  def self.put(built : Built, values) : ApiSpec::Reply
    ApiSpec.call("PUT", "/api/v1/settings", {values: values}.to_json, headers: admin, on: built.server)
  end
end

describe "the Settings API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  after_each { JoobQUI::Settings::Live.reset }

  it "is for admins in a console session only, reading included" do
    built = SettingsSpec.build
    routes = [{"GET", "/api/v1/settings"}, {"PUT", "/api/v1/settings"}, {"POST", "/api/v1/settings/test/redis"},
              {"POST", "/api/v1/settings/restart"}, {"GET", "/api/v1/settings/licence"}, {"POST", "/api/v1/settings/licence/disconnect"},
              {"POST", "/api/v1/settings/licence/reconnect"}, {"GET", "/api/v1/settings/licence/reconnect"}]
    routes.each do |method, path|
      body = method == "GET" ? nil : "{}"
      ApiSpec.call(method, path, body, headers: {} of String => String, on: built.server).status.should eq(401)
      ApiSpec.call(method, path, body, headers: ApiSpec::HEADER, on: built.server)["error"]["code"].as_s.should eq("forbidden_role")
      ApiSpec.call(method, path, body, headers: {"Authorization" => "Bearer #{AccessSpec::ENV_ADMIN}"}, on: built.server)["error"]["code"].as_s.should eq("env_token_admin")
      AccessSpec.login(JoobQUI::Api::Role::Operator)
      ApiSpec.call(method, path, body, headers: {} of String => String, on: built.server)["error"]["code"].as_s.should eq("forbidden_role")
      ApiSpec.browser.user = nil
    end
    built.probe.restarted.should eq(0)
    built.portal.disconnected.should be_empty
    ApiSpec.get("/api/v1/settings", headers: SettingsSpec.admin, on: built.server).status.should eq(200)
  end

  it "lists every setting with where its value comes from, locked when the environment sets it, and never a secret" do
    built = SettingsSpec.build(env: {"REDIS_HOST" => "env-redis", "HOST" => "127.0.0.1"}, operator: Set{"REDIS_HOST", "HOST"})
    built.store.write(SettingsSpec::SEALER, "SMTP_PASSWORD", SettingsSpec::SMTP_PASS, "ada")
    built.store.write(SettingsSpec::SEALER, "SMTP_HOST", "mail.example", "ada")
    listed = ApiSpec.get("/api/v1/settings", headers: SettingsSpec.admin, on: built.server)
    listed.status.should eq(200)
    listed.headers["Cache-Control"].should eq("no-store")
    listed["items"].as_a.size.should eq(JoobQUI::Settings::Catalog::ENTRIES.size)
    listed["groups"].as_a.map(&.["id"].as_s).should contain("sign_in")

    redis = SettingsSpec.item(listed, "REDIS_HOST")
    {redis["source"].as_s, redis["locked"].as_bool, redis["editable"].as_bool, redis["value"].as_s}.should eq({"environment", true, false, "env-redis"})
    database = SettingsSpec.item(listed, "DATABASE_URL")
    {database["source"].as_s, database["secret"].as_bool, database["set"].as_bool, database["value"].raw}.should eq({"file", true, true, nil})
    password = SettingsSpec.item(listed, "SMTP_PASSWORD")
    {password["source"].as_s, password["set"].as_bool, password["value"].raw, password["updated_by"].as_s}.should eq({"database", true, nil, "ada"})
    SettingsSpec.item(listed, "SMTP_HOST")["value"].as_s.should eq("mail.example")
    signup = SettingsSpec.item(listed, "JOOBQUI_SIGNUP")
    {signup["source"].as_s, signup["value"].raw, signup["default"].as_s, signup["options"].as_a.map(&.as_s)}.should eq({"default", nil, "closed", %w[closed invite open]})
    host = SettingsSpec.item(listed, "HOST")
    {host["editable"].as_bool, host["value"].as_s, host["source"].as_s}.should eq({false, "127.0.0.1", "environment"})
    SettingsSpec.item(listed, "SMTP_HOST")["apply"].as_s.should eq("live")
    listed.body.should_not contain("pg-very-secret")
    listed.body.should_not contain(SettingsSpec::SMTP_PASS)
  end

  it "saves a partial change in the database (a secret sealed), audited by name only, and says what waits for a restart" do
    built = SettingsSpec.build(started: {"JOOBQUI_SIGNUP" => nil.as(String?)})
    saved = SettingsSpec.put(built, {"JOOBQUI_SIGNUP" => "Invite", "SMTP_PASSWORD" => SettingsSpec::SMTP_PASS, "SMTP_PORT" => 2525})
    saved.status.should eq(200)
    saved.body.should_not contain(SettingsSpec::SMTP_PASS)
    SettingsSpec.item(saved, "JOOBQUI_SIGNUP")["value"].as_s.should eq("invite")
    SettingsSpec.item(saved, "JOOBQUI_SIGNUP")["pending_restart"].as_bool.should be_true
    SettingsSpec.item(saved, "SMTP_PORT")["pending_restart"].as_bool.should be_false # live
    saved["pending_restart"].as_a.map(&.["name"].as_s).should eq(["JOOBQUI_SIGNUP"])
    rows = built.store.rows.to_h { |row| {row.name, row.value} }
    rows["JOOBQUI_SIGNUP"].should eq("invite")
    rows["SMTP_PORT"].should eq("2525")
    rows["SMTP_PASSWORD"].should_not contain(SettingsSpec::SMTP_PASS)
    SettingsSpec::SEALER.open(rows["SMTP_PASSWORD"], "setting:SMTP_PASSWORD").should eq(SettingsSpec::SMTP_PASS)
    built.probe.notified.should eq(1)

    # Sign-up is an access setting: its intent row is written first (critical), then the outcome.
    AccessSpec.audit.events.select { |e| e.action == "settings.update" }.map(&.outcome).sort.should eq(%w[pending success])
    event = AccessSpec.audit.events.find! { |e| e.action == "settings.update" && e.outcome != "pending" }
    event.target.should eq("JOOBQUI_SIGNUP, SMTP_PASSWORD, SMTP_PORT")
    event.outcome.should eq("success")
    AccessSpec.audit.events.map(&.to_json).join.should_not contain(SettingsSpec::SMTP_PASS)

    # The same values again change nothing and wake no instance; null goes back to the default.
    SettingsSpec.put(built, {"JOOBQUI_SIGNUP" => "invite"}).status.should eq(200)
    built.probe.notified.should eq(1)
    cleared = SettingsSpec.put(built, {"JOOBQUI_SIGNUP" => nil})
    SettingsSpec.item(cleared, "JOOBQUI_SIGNUP")["source"].as_s.should eq("default")
    SettingsSpec.item(cleared, "JOOBQUI_SIGNUP")["pending_restart"].as_bool.should be_false
    built.store.rows.map(&.name).should_not contain("JOOBQUI_SIGNUP")
  end

  it "refuses a critical change when its audit row cannot be written first" do
    built = SettingsSpec.build
    AccessSpec.audit.fail = true
    refused = SettingsSpec.put(built, {"JOOBQUI_SIGNUP" => "open"})
    refused.status.should eq(503)
    built.store.rows.should be_empty
  end

  it "answers 422 naming every field that cannot be saved, and saves none of them" do
    built = SettingsSpec.build(env: {"SMTP_HOST" => "env-mail"}, operator: Set{"SMTP_HOST"})
    refused = SettingsSpec.put(built, {"NOPE" => "1", "SMTP_PORT" => "70000", "SMTP_HOST" => "other", "HOST" => "0.0.0.0",
                                       "JOOBQUI_SIGNUP" => "maybe", "JOOBQUI_MFA_REQUIRED_ROLES" => "admin,root",
                                       "JOOBQUI_OIDC_ISSUER" => "http://idp.example", "JOOBQUI_SDK_TOKEN" => "two\nlines",
                                       "JOOBQUI_SESSION_TTL_MINUTES" => "120"})
    refused.status.should eq(422)
    refused["error"]["code"].as_s.should eq("invalid_settings")
    fields = refused["error"]["details"]["fields"].as_h.transform_values(&.as_s)
    fields.keys.sort.should eq(%w[HOST JOOBQUI_MFA_REQUIRED_ROLES JOOBQUI_OIDC_ISSUER JOOBQUI_SDK_TOKEN JOOBQUI_SIGNUP NOPE SMTP_HOST SMTP_PORT])
    fields["SMTP_PORT"].should eq("must be from 1 to 65535")
    fields["SMTP_HOST"].should contain("set by the environment")
    fields["HOST"].should contain("read-only")
    refused.body.should_not contain("two\\nlines")
    built.store.rows.should be_empty
    SettingsSpec.put(built, {} of String => String).status.should eq(422)
    ApiSpec.call("PUT", "/api/v1/settings", %({"values": [1]}), headers: SettingsSpec.admin, on: built.server).status.should eq(422)
  end

  it "tests a connection before saving it, then writes it to the bootstrap file and keeps the licence" do
    built = SettingsSpec.build
    built.probe.redis_ok = false
    refused = SettingsSpec.put(built, {"REDIS_HOST" => "new-redis", "REDIS_PASS" => "redis-secret"})
    refused.status.should eq(422)
    refused["error"]["details"]["fields"]["REDIS_HOST"].as_s.should eq("was not saved: Redis: connection refused")
    built.probe.redis.last.should eq({"DATABASE_URL" => SettingsSpec::DB_URL, "REDIS_HOST" => "new-redis", "REDIS_PASS" => "redis-secret", "JOOBQUI_PUBLIC_URL" => "https://q.example"})
    built.bootstrap.load.not_nil!.values["REDIS_HOST"].should eq("redis.internal")

    built.probe.redis_ok = true
    saved = SettingsSpec.put(built, {"REDIS_HOST" => "new-redis", "REDIS_PASS" => "redis-secret"})
    saved.status.should eq(200)
    saved.body.should_not contain("redis-secret")
    SettingsSpec.item(saved, "REDIS_HOST")["pending_restart"].as_bool.should be_true
    document = built.bootstrap.load.not_nil!
    document.values["REDIS_HOST"].should eq("new-redis")
    document.values["REDIS_PASS"].should eq("redis-secret")
    document.license.should eq(SettingsSpec::OLD_KEY)
    document.installation_key.should eq(SettingsSpec::INSTALLKEY)
    AccessSpec.audit.events.map(&.to_json).join.should_not contain("redis-secret")

    built.probe.postgres_ok = false
    SettingsSpec.put(built, {"DATABASE_URL" => "postgres://u:p@elsewhere/db"})["error"]["details"]["fields"]["DATABASE_URL"].as_s.should contain("password authentication failed")
    SettingsSpec.put(built, {"DATABASE_URL" => nil})["error"]["details"]["fields"]["DATABASE_URL"].as_s.should contain("cannot be cleared")
    built.bootstrap.load.not_nil!.values["DATABASE_URL"].should eq(SettingsSpec::DB_URL)
  end

  it "does not move the public address under a licence issued for it" do
    built = SettingsSpec.build
    refused = SettingsSpec.put(built, {"JOOBQUI_PUBLIC_URL" => "https://new.example"})
    refused["error"]["details"]["fields"]["JOOBQUI_PUBLIC_URL"].as_s.should contain("Disconnect")
    SettingsSpec.put(built, {"JOOBQUI_PUBLIC_URL" => "https://q.example/path"})["error"]["details"]["fields"]["JOOBQUI_PUBLIC_URL"].as_s.should contain("without a path")
    unlicensed = SettingsSpec.build(license: nil)
    SettingsSpec.put(unlicensed, {"JOOBQUI_PUBLIC_URL" => "https://new.example/"}).status.should eq(200)
    unlicensed.bootstrap.load.not_nil!.values["JOOBQUI_PUBLIC_URL"].should eq("https://new.example")
  end

  it "tests Redis, PostgreSQL and mail with unsaved values over the saved ones" do
    built = SettingsSpec.build
    built.store.write(SettingsSpec::SEALER, "SMTP_PASSWORD", SettingsSpec::SMTP_PASS, "ada")
    tested = ApiSpec.post("/api/v1/settings/test/redis", {values: {"REDIS_PORT" => "6380"}}, headers: SettingsSpec.admin, on: built.server)
    {tested.status, tested["ok"].as_bool, tested["message"].as_s}.should eq({200, true, "Connected to Redis 7.4."})
    built.probe.redis.last["REDIS_PORT"].should eq("6380")
    built.probe.redis.last["REDIS_HOST"].should eq("redis.internal")

    built.probe.postgres_ok = false
    failed = ApiSpec.post("/api/v1/settings/test/postgres", {} of String => String, headers: SettingsSpec.admin, on: built.server)
    {failed.status, failed["ok"].as_bool}.should eq({200, false})
    built.probe.postgres.last.should eq(SettingsSpec::DB_URL)

    ApiSpec.post("/api/v1/settings/test/smtp", {values: {"SMTP_HOST" => "mail.example"}}, headers: SettingsSpec.admin, on: built.server)["error"]["details"]["fields"]["to"].as_s.should contain("email")
    mailed = ApiSpec.post("/api/v1/settings/test/smtp", {values: {"SMTP_HOST" => "mail.example", "SMTP_USERNAME" => "bot"}, to: "ada@example.com"}, headers: SettingsSpec.admin, on: built.server)
    mailed["ok"].as_bool.should be_true
    values, to = built.probe.mails.last
    {values["SMTP_HOST"], values["SMTP_PASSWORD"], values["SMTP_PORT"], to}.should eq({"mail.example", SettingsSpec::SMTP_PASS, "587", "ada@example.com"})
    mailed.body.should_not contain(SettingsSpec::SMTP_PASS)
    ApiSpec.post("/api/v1/settings/test/ldap", {} of String => String, headers: SettingsSpec.admin, on: built.server).status.should eq(404)
    AccessSpec.audit.events.select { |e| e.action == "settings.test" }.map(&.target).should contain("redis")
  end

  it "sends the test mail itself only when mail is configured, and never says the password" do
    JoobQUI::Settings::Admin.send_test_mail({"SMTP_HOST" => "smtp.example.com", "SMTP_USERNAME" => "bot"}, "a@example.com").ok.should be_false
    # Nothing listens on port 9 of this host: the error is named, the password is not.
    failed = JoobQUI::Settings::Admin.send_test_mail({"SMTP_HOST" => "127.0.0.1", "SMTP_PORT" => "9", "SMTP_USERNAME" => "bot", "SMTP_PASSWORD" => "hunter2-pass"}, "a@example.com")
    failed.ok.should be_false
    failed.message.should start_with("Mail:")
    failed.message.should_not contain("hunter2-pass")
  end

  it "restarts this instance on request, recorded in the audit log" do
    built = SettingsSpec.build
    restarting = ApiSpec.post("/api/v1/settings/restart", nil, headers: SettingsSpec.admin, on: built.server)
    {restarting.status, restarting["restarting"].as_bool}.should eq({202, true})
    built.probe.restarted.should eq(1)
    AccessSpec.audit.events.map(&.action).should contain("settings.restart")
  end

  it "shows the licence, disconnects it the way the command line does, and asks for force when the portal no longer knows it" do
    built = SettingsSpec.build
    licence = ApiSpec.get("/api/v1/settings/licence", headers: SettingsSpec.admin, on: built.server)
    {licence["connected"].as_bool, licence["organization_id"].as_s, licence["tier"].as_s, licence["signed_check_ins"].as_bool,
     licence["last_check_in"].as_i64, licence["restart_pending"].as_bool}.should eq({true, "org-1", "team", true, 1_800_000_000_000, false})
    licence.body.should_not contain(SettingsSpec::OLD_KEY)

    built.portal.refuse_disconnect = {"unauthorized", 401}
    refused = ApiSpec.post("/api/v1/settings/licence/disconnect", {} of String => String, headers: SettingsSpec.admin, on: built.server)
    {refused.status, refused["error"]["details"]["force_available"].as_bool}.should eq({409, true})
    built.bootstrap.load.not_nil!.license.should eq(SettingsSpec::OLD_KEY)
    built.portal.refuse_disconnect = {"license_service_unavailable", nil}
    ApiSpec.post("/api/v1/settings/licence/disconnect", {force: true}, headers: SettingsSpec.admin, on: built.server).status.should eq(502)
    built.bootstrap.load.not_nil!.license.should eq(SettingsSpec::OLD_KEY)

    built.portal.refuse_disconnect = nil
    gone = ApiSpec.post("/api/v1/settings/licence/disconnect", {} of String => String, headers: SettingsSpec.admin, on: built.server)
    {gone.status, gone["connected"].as_bool, gone["restart_pending"].as_bool}.should eq({200, false, true})
    built.portal.disconnected.should eq([SettingsSpec::OLD_KEY])
    built.bootstrap.load.not_nil!.license.should be_nil
    built.bootstrap.load.not_nil!.values["DATABASE_URL"].should eq(SettingsSpec::DB_URL)
    ApiSpec.post("/api/v1/settings/licence/disconnect", {} of String => String, headers: SettingsSpec.admin, on: built.server).status.should eq(409)
    AccessSpec.audit.events.count { |e| e.action == "licence.disconnect" && e.outcome != "pending" }.should eq(4)
  end

  it "reconnects by device code from the console, saves the new licence and restarts to use it" do
    built = SettingsSpec.build
    ApiSpec.get("/api/v1/settings/licence/reconnect", headers: SettingsSpec.admin, on: built.server).status.should eq(404)
    started = ApiSpec.post("/api/v1/settings/licence/reconnect", nil, headers: SettingsSpec.admin, on: built.server)
    {started.status, started["user_code"].as_s, started["verification_uri_complete"].as_s}.should eq({200, "ABCD-EFGH", "https://portal.example/ui/connect?code=ABCD-EFGH"})
    started.body.should_not contain("device-secret")
    built.portal.authorized.should eq(["https://q.example"])
    50.times do
      break if ApiSpec.get("/api/v1/settings/licence/reconnect", headers: SettingsSpec.admin, on: built.server)["status"].as_s == "connected"
      sleep 20.milliseconds
    end
    ApiSpec.get("/api/v1/settings/licence/reconnect", headers: SettingsSpec.admin, on: built.server)["status"].as_s.should eq("connected")
    document = built.bootstrap.load.not_nil!
    {document.license, document.installation_key}.should eq({"jq_lic_new", SettingsSpec::INSTALLKEY})
    # The old credentials stopped working on the portal: the instance restarts by itself with the new licence.
    built.probe.restarted.should eq(1)
    licence = ApiSpec.get("/api/v1/settings/licence", headers: SettingsSpec.admin, on: built.server)
    {licence["restart_pending"].as_bool, licence["organization_name"].as_s}.should eq({true, "Acme"})
    ApiSpec.get("/api/v1/settings", headers: SettingsSpec.admin, on: built.server)["pending_restart"].as_a.map(&.["name"].as_s).should eq(["licence"])
    AccessSpec.audit.events.map(&.action).should contain("licence.reconnect")
  end

  it "reconnects at the licence's own address when no public address is saved, and needs one without a licence" do
    built = SettingsSpec.build(file: {"DATABASE_URL" => SettingsSpec::DB_URL})
    ApiSpec.post("/api/v1/settings/licence/reconnect", nil, headers: SettingsSpec.admin, on: built.server).status.should eq(200)
    built.portal.authorized.should eq(["https://q.example"])
    unlicensed = SettingsSpec.build(license: nil, file: {"DATABASE_URL" => SettingsSpec::DB_URL})
    refused = ApiSpec.post("/api/v1/settings/licence/reconnect", nil, headers: SettingsSpec.admin, on: unlicensed.server)
    refused["error"]["details"]["fields"]["JOOBQUI_PUBLIC_URL"].as_s.should contain("must be set")
    unlicensed.portal.authorized.should be_empty
  end

  it "reloads the live settings when the version changes, with the environment still winning" do
    built = SettingsSpec.build(env: {"SMTP_FROM" => "env@example.com"}, operator: Set{"SMTP_FROM"})
    version = Atomic(Int32).new(0)
    built.admin.reload = -> { JoobQUI::Settings::Live.replace(built.admin.live_values) }
    stop = JoobQUI::Settings::Live.watch(-> { version.get.to_s.as(String?) }, built.admin.reload, every: 10.milliseconds)
    begin
      JoobQUI::EmailService.smtp_host.should eq("smtp.example.com")
      built.admin.live_values.has_key?("SMTP_FROM").should be_false
      built.store.write(SettingsSpec::SEALER, "SMTP_HOST", "mail.example", "other-instance")
      built.store.write(SettingsSpec::SEALER, "JOOBQUI_CLIENT_IP_HEADER", "X-Real-IP", "other-instance")
      version.add(1)
      50.times { break if JoobQUI::EmailService.smtp_host == "mail.example"; sleep 10.milliseconds }
      JoobQUI::EmailService.smtp_host.should eq("mail.example")
      JoobQUI::Settings::Live.value("JOOBQUI_CLIENT_IP_HEADER").should eq("X-Real-IP")
      # A save on this instance applies at once.
      SettingsSpec.put(built, {"SMTP_HOST" => nil}).status.should eq(200)
      JoobQUI::EmailService.smtp_host.should eq("smtp.example.com")
    ensure
      stop.set(true)
    end
  end
end
