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
    property refuse_authorize : String? = nil
    getter disconnected = [] of String
    getter authorized = [] of String

    def public_key(seed : Bytes) : String
      "pk"
    end

    def authorize(origin : String, name : String, public_key : String) : Authorization
      @authorized << origin
      if code = @refuse_authorize
        raise Refused.new(code, "The portal refused the connect.")
      end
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

  # A Redis that cannot be reached.
  class BrokenBoard < JoobQUI::Settings::ReconnectBoard
    def put(state : JoobQUI::Api::Views::Reconnect) : Nil
      raise IO::Error.new("down")
    end

    def get : JoobQUI::Api::Views::Reconnect?
      raise IO::Error.new("down")
    end
  end

  class Probe
    property redis_ok = true
    property postgres_ok = true
    getter redis = [] of Hash(String, String)
    getter postgres = [] of String
    getter mails = [] of {Hash(String, String), String}
    property notified = 0
    property notify_fails = false
    property restarted = 0
  end

  record Built, server : JoobQUI::Api::Server, admin : Admin, store : JoobQUI::Settings::MemoryStore,
    bootstrap : JoobQUI::Bootstrap::Store, portal : Portal, probe : Probe

  def self.build(env = {} of String => String, operator = Set(String).new, started = {} of String => String?,
                 license : String? = OLD_KEY, file = {"DATABASE_URL" => DB_URL, "REDIS_HOST" => "redis.internal", "JOOBQUI_PUBLIC_URL" => "https://q.example"},
                 sealer : JoobQUI::Settings::Sealer = SEALER, board : JoobQUI::Settings::ReconnectBoard = JoobQUI::Settings::MemoryBoard.new,
                 not_applied = [] of JoobQUI::Settings::Checks::Skipped,
                 redis_check : Proc(Hash(String, String), Result)? = nil, bootstrap_dir : String? = nil,
                 enterprise : Proc(Bool)? = nil, egress : JoobQUI::Api::Notifications::Egress? = nil) : Built
    # What the process started with: the file's values (as the bootstrap step put them in its environment), then *started*.
    started = file.transform_values(&.as(String?)).merge(started)
    dir = bootstrap_dir || File.tempname("joobqui-settings-spec")
    bootstrap = JoobQUI::Bootstrap::Store.new(dir, {} of String => String)
    bootstrap.save(file, license, INSTALLKEY)
    store = JoobQUI::Settings::MemoryStore.new
    portal = Portal.new
    probe = Probe.new
    options = {env: env, operator: operator, started: started, started_license: license,
               connector: portal,
               runtime: -> { JoobQUI::Settings::Runtime.new("active", true, "team", Time.unix(1_800_000_000)).as(JoobQUI::Settings::Runtime?) },
               notify: -> { raise "redis down" if probe.notify_fails; probe.notified += 1; nil },
               restart: -> { probe.restarted += 1; nil },
               redis_check: redis_check || ->(values : Hash(String, String)) { probe.redis << values; Result.new(probe.redis_ok, probe.redis_ok ? "Connected to Redis 7.4." : "Redis: connection refused") },
               postgres_check: ->(url : String) { probe.postgres << url; Result.new(probe.postgres_ok, probe.postgres_ok ? "Connected to PostgreSQL 16." : "PostgreSQL: password authentication failed") },
               smtp_check: ->(values : Hash(String, String), to : String) { probe.mails << {values, to}; Result.new(true, "Sent a test message to #{to}.") },
               pause: ->(_span : Time::Span) { sleep 5.milliseconds }, board: board, not_applied: not_applied,
               egress: egress || JoobQUI::Api::Notifications::Egress.new}
    admin = Admin.new(bootstrap, store, sealer, **options)
    Built.new(AccessSpec.server(settings: admin, enterprise: enterprise), admin, store, bootstrap, portal, probe)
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
      ApiSpec.call(method, path, body, headers: {"Authorization" => "Bearer #{AccessSpec::ENV_ADMIN}"}, on: built.server)["error"]["code"].as_s.should eq("session_required")
      AccessSpec.login(JoobQUI::Api::Role::Operator)
      ApiSpec.call(method, path, body, headers: {} of String => String, on: built.server)["error"]["code"].as_s.should eq("forbidden_role")
      ApiSpec.browser.user = nil
    end
    built.probe.restarted.should eq(0)
    built.portal.disconnected.should be_empty
    ApiSpec.get("/api/v1/settings", headers: SettingsSpec.admin, on: built.server).status.should eq(200)
  end

  it "refuses an environment admin token even where it may manage access" do
    built = SettingsSpec.build
    ENV["JOOBQUI_ALLOW_ENV_TOKEN_ADMIN"] = "true"
    begin
      env_admin = {"Authorization" => "Bearer #{AccessSpec::ENV_ADMIN}"}
      # It may manage tokens, so the switch is on...
      ApiSpec.get("/api/v1/tokens", headers: env_admin, on: built.server).status.should eq(200)
      # ...but never the settings that decide what protects every route.
      refused = ApiSpec.call("PUT", "/api/v1/settings", {values: {"JOOBQUI_SIGNUP" => "open"}}.to_json, headers: env_admin, on: built.server)
      {refused.status, refused["error"]["code"].as_s}.should eq({403, "session_required"})
      built.store.rows.should be_empty
    ensure
      ENV.delete("JOOBQUI_ALLOW_ENV_TOKEN_ADMIN")
    end
  end

  it "lists every setting with where its value comes from, locked when the environment sets it, and never a secret" do
    built = SettingsSpec.build(env: {"REDIS_HOST" => "env-redis", "HOST" => "127.0.0.1"}, operator: Set{"REDIS_HOST", "HOST"})
    # What the process or the image decides is not listed, even when the environment sets it.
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
    names = listed["items"].as_a.map(&.["name"].as_s)
    %w[HOST PORT CRYSTAL_ENV JOOBQ_ENV LOG_LEVEL JOOBQUI_DEPLOYMENT_NAME].each { |name| names.should_not contain(name) }
    listed["items"].as_a.all?(&.["store"].as_s.in?("file", "database")).should be_true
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
    fields["HOST"].should eq(fields["NOPE"])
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
    refused["error"]["details"]["fields"]["REDIS_HOST"].as_s.should eq("was not saved: Redis: unreachable.")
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
    SettingsSpec.put(built, {"DATABASE_URL" => "postgres://u:p@elsewhere/db"})["error"]["details"]["fields"]["DATABASE_URL"].as_s.should contain("needs confirm")
    refused_db = ApiSpec.call("PUT", "/api/v1/settings", {values: {"DATABASE_URL" => "postgres://u:p@elsewhere/db"}, confirm: true}.to_json, headers: SettingsSpec.admin, on: built.server)
    refused_db["error"]["details"]["fields"]["DATABASE_URL"].as_s.should eq("was not saved: PostgreSQL: authentication failed.")
    cleared = ApiSpec.call("PUT", "/api/v1/settings", {values: {"DATABASE_URL" => nil}, confirm: true}.to_json, headers: SettingsSpec.admin, on: built.server)
    cleared["error"]["details"]["fields"]["DATABASE_URL"].as_s.should contain("cannot be cleared")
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
    built.store.write(SettingsSpec::SEALER, "SMTP_HOST", "mail.example", "ada")
    built.store.write(SettingsSpec::SEALER, "SMTP_USERNAME", "bot", "ada")
    tested = ApiSpec.post("/api/v1/settings/test/redis", {values: {"REDIS_PORT" => "6380"}}, headers: SettingsSpec.admin, on: built.server)
    {tested.status, tested["ok"].as_bool, tested["message"].as_s}.should eq({200, true, "Connected to Redis 7.4."})
    built.probe.redis.last["REDIS_PORT"].should eq("6380")
    built.probe.redis.last["REDIS_HOST"].should eq("redis.internal")

    built.probe.postgres_ok = false
    failed = ApiSpec.post("/api/v1/settings/test/postgres", {} of String => String, headers: SettingsSpec.admin, on: built.server)
    {failed.status, failed["ok"].as_bool}.should eq({200, false})
    built.probe.postgres.last.should eq(SettingsSpec::DB_URL)

    ApiSpec.post("/api/v1/settings/test/smtp", {values: {"SMTP_HOST" => "mail.example"}}, headers: SettingsSpec.admin, on: built.server)["error"]["details"]["fields"]["to"].as_s.should contain("email")
    mailed = ApiSpec.post("/api/v1/settings/test/smtp", {values: {"SMTP_FROM" => "ops@example.com"}, to: "ada@example.com"}, headers: SettingsSpec.admin, on: built.server)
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
    {refused.status, refused["error"]["code"].as_s, refused["error"]["details"]["force_available"].as_bool}.should eq({409, "invalid_license_credentials", true})
    built.bootstrap.load.not_nil!.license.should eq(SettingsSpec::OLD_KEY)
    # A clock the portal finds off is fixed on this host: no force is offered for it.
    built.portal.refuse_disconnect = {"signature_clock_skew", 401}
    skewed = ApiSpec.post("/api/v1/settings/licence/disconnect", {} of String => String, headers: SettingsSpec.admin, on: built.server)
    {skewed.status, skewed["error"]["code"].as_s}.should eq({502, "signature_clock_skew"})
    skewed["error"]["message"].as_s.should_not contain("force")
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
    AccessSpec.audit.events.count { |e| e.action == "licence.disconnect" && e.outcome != "pending" }.should eq(5)
  end

  it "answers each portal refusal with the API code it means, keeping the portal's message and force_available" do
    built = SettingsSpec.build
    disconnect = -> { ApiSpec.post("/api/v1/settings/licence/disconnect", {} of String => String, headers: SettingsSpec.admin, on: built.server) }

    # The portal no longer accepts the deployment's credentials (or the installation key's signature): forceable.
    {"unauthorized", "signature_invalid", "signature_required", "signature_replayed"}.each do |portal_code|
      built.portal.refuse_disconnect = {portal_code, 401}
      refused = disconnect.call
      {refused.status, refused["error"]["code"].as_s, refused["error"]["message"].as_s, refused["error"]["details"]["force_available"].as_bool}
        .should eq({409, "invalid_license_credentials", "The portal refused. Disconnect with force to remove the licence here anyway.", true})
      refused["error"]["jq_code"].as_s.should eq(JoobQUI::Api::ErrorCodes.jq("invalid_license_credentials").not_nil!)
    end

    # The portal's own codes with no meaning here (rate_limited is also the API's code for this server's own limit).
    {"rate_limited" => 429, "licensing_unavailable" => 503, "something_new" => 400}.each do |portal_code, status|
      built.portal.refuse_disconnect = {portal_code, status}
      foreign = disconnect.call
      {foreign.status, foreign["error"]["code"].as_s, foreign["error"]["message"].as_s}.should eq({502, "license_service_unavailable", "The portal refused."})
      foreign["error"]["jq_code"].as_s.should eq(JoobQUI::Api::ErrorCodes.jq("license_service_unavailable").not_nil!)
    end

    built.portal.refuse_disconnect = {"deployment_disabled", 403}
    disabled = disconnect.call
    {disabled.status, disabled["error"]["code"].as_s}.should eq({502, "deployment_disabled"})
    disabled["error"]["jq_code"].as_s.should eq(JoobQUI::Api::ErrorCodes.jq("deployment_disabled").not_nil!)

    built.portal.refuse_disconnect = {"invalid_license_configuration", nil}
    unreadable = disconnect.call
    {unreadable.status, unreadable["error"]["code"].as_s}.should eq({502, "invalid_license_configuration"})
  end

  it "answers the portal's refusal of a reconnect with its own code when the API has one for it" do
    built = SettingsSpec.build
    reconnect = -> { ApiSpec.post("/api/v1/settings/licence/reconnect", nil, headers: SettingsSpec.admin, on: built.server) }

    {"https_origin_required", "invalid_installation_key", "too_many_pending_requests"}.each do |portal_code|
      built.portal.refuse_authorize = portal_code
      refused = reconnect.call
      {refused.status, refused["error"]["code"].as_s, refused["error"]["message"].as_s}.should eq({502, portal_code, "The portal refused the connect."})
      refused["error"]["jq_code"].as_s.should eq(JoobQUI::Api::ErrorCodes.jq(portal_code).not_nil!)
    end
    built.portal.refuse_authorize = "rate_limited"
    reconnect.call["error"]["code"].as_s.should eq("license_service_unavailable")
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

  it "refuses a change the next start would refuse, but not one the environment already broke" do
    built = SettingsSpec.build(env: {"CRYSTAL_ENV" => "production"})
    fields = SettingsSpec.put(built, {"JOOBQUI_SDK_TOKEN" => "short-token"})["error"]["details"]["fields"]
    fields["JOOBQUI_SDK_TOKEN"].as_s.should contain("too weak")
    SettingsSpec.put(built, {"JOOBQUI_SDK_TOKEN" => "a" * 40})["error"]["details"]["fields"]["JOOBQUI_SDK_TOKEN"].as_s.should contain("too weak")
    SettingsSpec.put(built, {"JOOBQUI_OIDC_ISSUER" => "https://idp.example"})["error"]["details"]["fields"]["JOOBQUI_OIDC_ISSUER"].as_s.should contain("JOOBQUI_OIDC_CLIENT_ID is required")
    SettingsSpec.put(built, {"JOOBQUI_OIDC_ISSUER" => "https://idp.example/?x=1", "JOOBQUI_OIDC_CLIENT_ID" => "c", "JOOBQUI_OIDC_CLIENT_SECRET" => "s"})["error"]["details"]["fields"]["JOOBQUI_OIDC_ISSUER"].as_s.should contain("query or fragment")
    SettingsSpec.put(built, {"JOOBQUI_OIDC_ISSUER" => "https://idp.example", "JOOBQUI_OIDC_CLIENT_ID" => "c", "JOOBQUI_OIDC_CLIENT_SECRET" => "s", "JOOBQUI_OIDC_SCOPES" => "email"})["error"]["details"]["fields"].as_h.values.map(&.as_s).join.should contain("openid")
    SettingsSpec.put(built, {"JOOBQUI_OIDC_ISSUER" => "https://idp.example", "JOOBQUI_OIDC_CLIENT_ID" => "c", "JOOBQUI_OIDC_CLIENT_SECRET" => "s", "JOOBQUI_OIDC_ROLE_MAP" => "admins=root"})["error"]["details"]["fields"].as_h.values.map(&.as_s).join.should contain("JOOBQUI_OIDC_ROLE_MAP")
    SettingsSpec.put(built, {"JOOBQUI_DB_IDLE_POOL_SIZE" => "30"})["error"]["details"]["fields"]["JOOBQUI_DB_IDLE_POOL_SIZE"].as_s.should contain("cannot exceed")
    SettingsSpec.put(built, {"JOOBQUI_REQUIRE_EMAIL_VERIFICATION" => true})["error"]["details"]["fields"]["JOOBQUI_REQUIRE_EMAIL_VERIFICATION"].as_s.should contain("production refuses to start")
    SettingsSpec.put(built, {"JOOBQUI_WORKFLOW_ATTRIBUTES" => "customer:keyword,oops"})["error"]["details"]["fields"]["JOOBQUI_WORKFLOW_ATTRIBUTES"].as_s.should contain("name:type")
    built.store.rows.should be_empty
    # A complete single sign-on and a strong token are fine.
    SettingsSpec.put(built, {"JOOBQUI_OIDC_ISSUER" => "https://idp.example", "JOOBQUI_OIDC_CLIENT_ID" => "c", "JOOBQUI_OIDC_CLIENT_SECRET" => "s", "JOOBQUI_SDK_TOKEN" => "0123456789abcdef0123456789abcdef"}).status.should eq(200)

    # The environment's own weak token is not the change's fault: an unrelated save still goes through.
    broken = SettingsSpec.build(env: {"CRYSTAL_ENV" => "production", "JOOBQUI_SDK_TOKEN" => "weak"}, operator: Set{"JOOBQUI_SDK_TOKEN"})
    SettingsSpec.put(broken, {"JOOBQUI_SIGNUP" => "invite"}).status.should eq(200)
  end

  it "sends from this server's own address when no sender is set, never the vendor's" do
    JoobQUI::EmailService.default_from("ops@example.com", "smtp.example.net").should eq("ops@example.com")
    JoobQUI::EmailService.default_from("apikey", "smtp.example.net").should eq("noreply@smtp.example.net")
    JoobQUI::EmailService.default_from("a b@example.com", "smtp.example.net").should eq("noreply@smtp.example.net")
    JoobQUI::EmailService.default_from(nil, nil).should eq("noreply@localhost")
  end

  it "keeps paths on the server's disk out of the browser's reach" do
    built = SettingsSpec.build
    fields = SettingsSpec.put(built, {"JOOBQUI_UI_DIR" => "/data", "JOOBQUI_WORKFLOW_ARCHIVE_DIR" => "/data"})["error"]["details"]["fields"]
    fields.as_h.keys.sort.should eq(%w[JOOBQUI_UI_DIR JOOBQUI_WORKFLOW_ARCHIVE_DIR])
    built.store.rows.should be_empty
    listed = ApiSpec.get("/api/v1/settings", headers: SettingsSpec.admin, on: built.server)
    listed["items"].as_a.map(&.["name"].as_s).should_not contain("JOOBQUI_UI_DIR")
  end

  it "audits mail, retention and alert changes critically, and keeps at least 30 days of audit events" do
    built = SettingsSpec.build
    {"SMTP_HOST" => "mail.example", "JOOBQUI_DLQ_RETENTION_DAYS" => "10", "JOOBQUI_ALERT_NOTIFICATIONS" => "off"}.each do |name, value|
      AccessSpec.audit.fail = true
      SettingsSpec.put(built, {name => value}).status.should eq(503)
      AccessSpec.audit.fail = false
    end
    built.store.rows.should be_empty
    SettingsSpec.put(built, {"JOOBQUI_AUDIT_RETENTION_DAYS" => "7"})["error"]["details"]["fields"]["JOOBQUI_AUDIT_RETENTION_DAYS"].as_s.should eq("must be from 30 to 36500")
  end

  it "seals everything before it writes anything, writes the rows together, and survives a lost notice" do
    unsealable = SettingsSpec.build(sealer: JoobQUI::Settings::NoSealer.new)
    refused = SettingsSpec.put(unsealable, {"JOOBQUI_SIGNUP" => "invite", "SMTP_PASSWORD" => "pw-1"})
    {refused.status, refused["error"]["code"].as_s}.should eq({503, "secrets_key_required"})
    unsealable.store.rows.should be_empty

    built = SettingsSpec.build
    built.store.fail_next = DB::Error.new("connection lost")
    failed = SettingsSpec.put(built, {"JOOBQUI_SIGNUP" => "invite", "REDIS_HOST" => "other-redis"})
    {failed.status, failed["error"]["code"].as_s}.should eq({503, "settings_unavailable"})
    failed.body.should_not contain("connection lost")
    built.store.rows.should be_empty
    built.bootstrap.load.not_nil!.values["REDIS_HOST"].should eq("redis.internal") # the file is written after the rows
    AccessSpec.audit.events.select { |e| e.action == "settings.update" }.map(&.outcome).should contain("failure")

    built.probe.notify_fails = true
    SettingsSpec.put(built, {"JOOBQUI_SIGNUP" => "invite"}).status.should eq(200)
    built.store.rows.map(&.name).should eq(["JOOBQUI_SIGNUP"])
  end

  it "sends a saved password only to its own server, and limits how many tests run" do
    built = SettingsSpec.build(file: {"DATABASE_URL" => SettingsSpec::DB_URL, "REDIS_HOST" => "redis.internal", "REDIS_PASS" => "stored-redis-pw"})
    built.store.write(SettingsSpec::SEALER, "SMTP_HOST", "mail.example", "ada")
    built.store.write(SettingsSpec::SEALER, "SMTP_USERNAME", "bot", "ada")
    built.store.write(SettingsSpec::SEALER, "SMTP_PASSWORD", SettingsSpec::SMTP_PASS, "ada")
    elsewhere = ApiSpec.post("/api/v1/settings/test/redis", {values: {"REDIS_HOST" => "attacker.example"}}, headers: SettingsSpec.admin, on: built.server)
    elsewhere["error"]["details"]["fields"]["REDIS_PASS"].as_s.should contain("must be entered again in the same change")
    built.probe.redis.should be_empty
    ApiSpec.post("/api/v1/settings/test/redis", {values: {"REDIS_HOST" => "attacker.example", "REDIS_PASS" => "typed"}}, headers: SettingsSpec.admin, on: built.server)["ok"].as_bool.should be_true
    built.probe.redis.last["REDIS_PASS"].should eq("typed")
    # The same server keeps its saved password.
    ApiSpec.post("/api/v1/settings/test/redis", {} of String => String, headers: SettingsSpec.admin, on: built.server)
    built.probe.redis.last["REDIS_PASS"].should eq("stored-redis-pw")
    ApiSpec.post("/api/v1/settings/test/smtp", {values: {"SMTP_HOST" => "attacker.example"}, to: "a@example.com"}, headers: SettingsSpec.admin, on: built.server)["error"]["details"]["fields"]["SMTP_PASSWORD"].as_s.should contain("must be entered again in the same change")
    built.probe.mails.should be_empty

    # Ten tests a minute per client.
    6.times { ApiSpec.post("/api/v1/settings/test/postgres", {} of String => String, headers: SettingsSpec.admin, on: built.server).status.should eq(200) }
    ApiSpec.post("/api/v1/settings/test/postgres", {} of String => String, headers: SettingsSpec.admin, on: built.server).status.should eq(429)
  end

  it "never sends a saved password to the server a save points at, and says when the environment holds it" do
    built = SettingsSpec.build(file: {"DATABASE_URL" => SettingsSpec::DB_URL, "REDIS_HOST" => "redis.internal", "REDIS_PASS" => "stored-redis-pw"})
    refused = SettingsSpec.put(built, {"REDIS_HOST" => "evil.example"})
    refused["error"]["details"]["fields"]["REDIS_PASS"].as_s.should contain("must be entered again in the same change")
    built.probe.redis.should be_empty # nothing connected
    built.bootstrap.load.not_nil!.values["REDIS_HOST"].should eq("redis.internal")
    SettingsSpec.put(built, {"REDIS_HOST" => "evil.example", "REDIS_PASS" => "its-own-pw"}).status.should eq(200)
    built.probe.redis.last["REDIS_PASS"].should eq("its-own-pw")

    # A password inside a saved URL counts too, unless the change brings its own URL.
    url = SettingsSpec.build(file: {"DATABASE_URL" => SettingsSpec::DB_URL, "REDIS_URL" => "redis://:url-pw@redis.internal:6379"})
    SettingsSpec.put(url, {"REDIS_PORT" => "6380"})["error"]["details"]["fields"]["REDIS_URL"].as_s.should contain("must be entered again in the same change")
    url.probe.redis.should be_empty

    locked = SettingsSpec.build(env: {"REDIS_PASS" => "env-pw"}, operator: Set{"REDIS_PASS"})
    message = SettingsSpec.put(locked, {"REDIS_HOST" => "evil.example"})["error"]["details"]["fields"]["REDIS_PASS"].as_s
    message.should contain("set by the environment")
    ApiSpec.post("/api/v1/settings/test/redis", {values: {"REDIS_HOST" => "evil.example"}}, headers: SettingsSpec.admin, on: locked.server)["error"]["details"]["fields"]["REDIS_PASS"].as_s.should contain("set by the environment")
    locked.probe.redis.should be_empty
  end

  it "keeps every saved secret on its own server: mail, single sign-on, and Redis without TLS (on save and on test)" do
    built = SettingsSpec.build(file: {"DATABASE_URL" => SettingsSpec::DB_URL, "REDIS_HOST" => "redis.internal", "REDIS_PASS" => "stored-redis-pw", "REDIS_TLS" => "true"})
    {"SMTP_HOST" => "mail.example", "SMTP_USERNAME" => "bot", "SMTP_PASSWORD" => SettingsSpec::SMTP_PASS,
     "JOOBQUI_OIDC_ISSUER" => "https://idp.example", "JOOBQUI_OIDC_CLIENT_ID" => "client", "JOOBQUI_OIDC_CLIENT_SECRET" => "oidc-secret"}.each do |name, value|
      built.store.write(SettingsSpec::SEALER, name, value, "ada")
    end
    rows = built.store.rows.map { |row| {row.name, row.value} }.sort
    # Mail is live: a new host would get the next reset mail's login. Refused, nothing saved, nothing sent.
    {"SMTP_HOST" => "evil.example", "SMTP_PORT" => "2525", "SMTP_USERNAME" => "other"}.each do |name, value|
      SettingsSpec.put(built, {name => value})["error"]["details"]["fields"]["SMTP_PASSWORD"].as_s.should contain("must be entered again")
    end
    # The client secret goes to the issuer's token endpoint.
    {"JOOBQUI_OIDC_ISSUER" => "https://evil.example", "JOOBQUI_OIDC_CLIENT_ID" => "other"}.each do |name, value|
      SettingsSpec.put(built, {name => value})["error"]["details"]["fields"]["JOOBQUI_OIDC_CLIENT_SECRET"].as_s.should contain("must be entered again")
    end
    # Turning TLS or the certificate check off is a new way to the same server: the password must come with it.
    SettingsSpec.put(built, {"REDIS_TLS" => false})["error"]["details"]["fields"]["REDIS_PASS"].as_s.should contain("must be entered again")
    SettingsSpec.put(built, {"REDIS_TLS_VERIFY" => false})["error"]["details"]["fields"]["REDIS_PASS"].as_s.should contain("must be entered again")
    built.store.rows.map { |row| {row.name, row.value} }.sort.should eq(rows)
    built.bootstrap.load.not_nil!.values["REDIS_TLS"].should eq("true")
    built.probe.redis.should be_empty
    # The same on the test routes, before anything connects.
    ApiSpec.post("/api/v1/settings/test/redis", {values: {"REDIS_TLS_VERIFY" => false}}, headers: SettingsSpec.admin, on: built.server)["error"]["details"]["fields"]["REDIS_PASS"].as_s.should contain("must be entered again")
    ApiSpec.post("/api/v1/settings/test/smtp", {values: {"SMTP_PORT" => "2525"}, to: "a@example.com"}, headers: SettingsSpec.admin, on: built.server)["error"]["details"]["fields"]["SMTP_PASSWORD"].as_s.should contain("must be entered again")
    built.probe.redis.should be_empty
    built.probe.mails.should be_empty
    # With the secret in the same change it is the change's own.
    SettingsSpec.put(built, {"SMTP_HOST" => "new-mail.example", "SMTP_PASSWORD" => "new-pw"}).status.should eq(200)
    SettingsSpec.put(built, {"JOOBQUI_OIDC_ISSUER" => "https://idp2.example", "JOOBQUI_OIDC_CLIENT_SECRET" => "new-secret"}).status.should eq(200)
    # Moving to another server with the same password: re-entering the saved password counts as bringing it.
    SettingsSpec.put(built, {"SMTP_HOST" => "mail3.example", "SMTP_PASSWORD" => "new-pw"}).status.should eq(200)
    SettingsSpec.put(built, {"JOOBQUI_OIDC_ISSUER" => "https://idp3.example", "JOOBQUI_OIDC_CLIENT_SECRET" => "new-secret"}).status.should eq(200)
    # Turning mail or single sign-on off sends the secret nowhere, so it needs no secret.
    SettingsSpec.put(built, {"SMTP_HOST" => nil}).status.should eq(200)
    SettingsSpec.put(built, {"JOOBQUI_OIDC_ISSUER" => nil}).status.should eq(200)
    built.probe.mails.should be_empty

    locked = SettingsSpec.build(env: {"SMTP_PASSWORD" => "env-pw", "SMTP_USERNAME" => "bot"}, operator: Set{"SMTP_PASSWORD", "SMTP_USERNAME"})
    SettingsSpec.put(locked, {"SMTP_HOST" => "evil.example"})["error"]["details"]["fields"]["SMTP_PASSWORD"].as_s.should contain("set by the environment")
    locked.store.rows.should be_empty
  end

  it "gives the bootstrap file's lock back while the rows are committed" do
    built = SettingsSpec.build
    free = nil.as(Bool?)
    built.store.on_put = -> {
      File.open(File.join(built.bootstrap.dir, JoobQUI::Bootstrap::Store::LOCK_FILE), "w") do |file|
        free = begin
          file.flock_exclusive(blocking: false) { true }
        rescue IO::Error
          false
        end
      end
      nil
    }
    SettingsSpec.put(built, {"JOOBQUI_SIGNUP" => "invite", "REDIS_HOST" => "other-redis"}).status.should eq(200)
    free.should be_true
    built.bootstrap.load.not_nil!.values["REDIS_HOST"].should eq("other-redis")
  end

  it "shows this instance's reconnect when the board cannot be read" do
    built = SettingsSpec.build(board: SettingsSpec::BrokenBoard.new)
    built.portal.approve = false
    ApiSpec.post("/api/v1/settings/licence/reconnect", nil, headers: SettingsSpec.admin, on: built.server).status.should eq(200)
    built.admin.reconnect_state.not_nil!.user_code.should eq("ABCD-EFGH")
  end

  it "shows saved values the start left out, with why, and does not count them as waiting for a restart" do
    skipped = [JoobQUI::Settings::Checks::Skipped.new("JOOBQUI_SIGNUP", "email verification could not be applied", "sign-up is CLOSED for this run")]
    built = SettingsSpec.build(not_applied: skipped, started: {"JOOBQUI_SIGNUP" => "closed".as(String?)})
    built.store.write(SettingsSpec::SEALER, "JOOBQUI_SIGNUP", "open", "ada")
    listed = ApiSpec.get("/api/v1/settings", headers: SettingsSpec.admin, on: built.server)
    listed["not_applied"].as_a.map { |n| {n["name"].as_s, n["effect"].as_s} }.should eq([{"JOOBQUI_SIGNUP", "sign-up is CLOSED for this run"}])
    signup = SettingsSpec.item(listed, "JOOBQUI_SIGNUP")
    signup["not_applied"].as_s.should contain("sign-up is CLOSED")
    signup["pending_restart"].as_bool.should be_false
    listed["pending_restart"].as_a.should be_empty
  end

  it "refuses a mixed change whose file cannot be written before it commits any row" do
    built = SettingsSpec.build
    # The data directory cannot take the file's lock (its lock file is a directory): as root a read-only mode would not stop it.
    Dir.mkdir(File.join(built.bootstrap.dir, JoobQUI::Bootstrap::Store::LOCK_FILE))
    failed = SettingsSpec.put(built, {"JOOBQUI_SIGNUP" => "invite", "REDIS_HOST" => "other-redis"})
    {failed.status, failed["error"]["code"].as_s}.should eq({503, "data_dir_not_writable"})
    built.store.rows.should be_empty
    built.probe.notified.should eq(0)
  end

  it "refuses an environment token list holding a token instead of its hash" do
    built = SettingsSpec.build
    SettingsSpec.put(built, {"JOOBQUI_API_TOKENS" => "my-plain-token"})["error"]["details"]["fields"]["JOOBQUI_API_TOKENS"].as_s.should contain("SHA-256")
    SettingsSpec.put(built, {"JOOBQUI_API_TOKENS" => "#{"a" * 64}:viewer,#{"b" * 64}"}).status.should eq(200)
  end

  it "shows a newer reconnect from the board over this instance's finished one" do
    board = JoobQUI::Settings::MemoryBoard.new
    built = SettingsSpec.build(board: board)
    built.portal.approve = false
    ApiSpec.post("/api/v1/settings/licence/reconnect", nil, headers: SettingsSpec.admin, on: built.server)
    built.admin.reconnect_state.not_nil!.status.should eq("pending")
    # Another instance starts a new code while this one is still pending: this one is shown.
    board.put(JoobQUI::Api::Views::Reconnect.new("pending", "NEWC-ODE1", "https://portal.example/ui/connect", "https://portal.example/ui/connect?code=NEWC-ODE1", 600, nil))
    built.admin.reconnect_state.not_nil!.user_code.should eq("ABCD-EFGH") # still pending here: this one
    built.portal.approve = true
    50.times { break if board.get.try(&.status) == "connected"; sleep 20.milliseconds }
    # This one finished; a newer one started elsewhere wins.
    board.put(JoobQUI::Api::Views::Reconnect.new("pending", "NEWC-ODE1", "https://portal.example/ui/connect", "https://portal.example/ui/connect?code=NEWC-ODE1", 600, nil))
    built.admin.reconnect_state.not_nil!.user_code.should eq("NEWC-ODE1")
  end

  it "takes the last test slot atomically when many ask at once" do
    JoobQUI::Bootstrap::ConnectionCheck.running.should eq(0)
    release = Channel(Nil).new
    started = Atomic(Int32).new(0)
    busy = Atomic(Int32).new(0)
    20.times do
      spawn do
        begin
          JoobQUI::Bootstrap::ConnectionCheck.within("Hang", cap: 4) { started.add(1); release.receive; JoobQUI::Bootstrap::ConnectionCheck::Result.new(true, "") }
        rescue JoobQUI::Bootstrap::ConnectionCheck::Busy
          busy.add(1)
        end
      end
    end
    sleep 50.milliseconds
    {started.get, busy.get, JoobQUI::Bootstrap::ConnectionCheck.running}.should eq({4, 16, 4})
    4.times { release.send(nil) }
    sleep 20.milliseconds
    JoobQUI::Bootstrap::ConnectionCheck.running.should eq(0)
  end

  it "refuses a test while too many are still running, counting the ones it stopped waiting for" do
    built = SettingsSpec.build(redis_check: ->(_values : Hash(String, String)) {
      JoobQUI::Bootstrap::ConnectionCheck.within("Redis", cap: JoobQUI::Settings::Admin::MAX_CHECKS) { JoobQUI::Bootstrap::ConnectionCheck::Result.new(true, "Connected.") }
    })
    release = Channel(Nil).new
    JoobQUI::Settings::Admin::MAX_CHECKS.times do
      spawn { JoobQUI::Bootstrap::ConnectionCheck.within("Hang") { release.receive; JoobQUI::Bootstrap::ConnectionCheck::Result.new(true, "") } }
    end
    Fiber.yield
    JoobQUI::Bootstrap::ConnectionCheck.running.should eq(JoobQUI::Settings::Admin::MAX_CHECKS)
    busy = ApiSpec.post("/api/v1/settings/test/redis", {} of String => String, headers: SettingsSpec.admin, on: built.server)
    {busy.status, busy.headers["Retry-After"]?}.should eq({429, "10"})
    JoobQUI::Settings::Admin::MAX_CHECKS.times { release.send(nil) }
    sleep 20.milliseconds
    JoobQUI::Bootstrap::ConnectionCheck.running.should eq(0)
  end

  it "answers failed connection tests in coarse words" do
    {
      "Redis: NOAUTH Authentication required."                                 => "Redis: authentication failed.",
      "PostgreSQL: password authentication failed for user x"                  => "PostgreSQL: authentication failed.",
      "Mail: SMTP server answered 535 where 235 was expected"                  => "Mail: authentication failed.",
      "Redis did not answer within 5 seconds."                                 => "Redis: timed out.",
      "Redis: SSL_connect: certificate verify failed"                          => "Redis: TLS failed.",
      "PostgreSQL: Error connecting to 'db.internal:5432': Connection refused" => "PostgreSQL: unreachable.",
    }.each do |found, said|
      JoobQUI::Settings::Admin.coarse(found.split(':').first.split(' ').first, JoobQUI::Bootstrap::ConnectionCheck::Result.new(false, found)).message.should eq(said)
    end
    JoobQUI::Settings::Admin.coarse("Redis", JoobQUI::Bootstrap::ConnectionCheck::Result.new(true, "Connected to Redis 7.4.")).message.should eq("Connected to Redis 7.4.")
  end

  it "audits how a reconnect ended, and shows its status on every instance" do
    board = JoobQUI::Settings::MemoryBoard.new
    built = SettingsSpec.build(board: board)
    built.portal.approve = false
    ApiSpec.post("/api/v1/settings/licence/reconnect", nil, headers: SettingsSpec.admin, on: built.server).status.should eq(200)
    # Another instance (its own admin, same board) sees the pending code, never the device code.
    other = SettingsSpec.build(board: board)
    seen = ApiSpec.get("/api/v1/settings/licence/reconnect", headers: SettingsSpec.admin, on: other.server)
    {seen.status, seen["status"].as_s, seen["user_code"].as_s}.should eq({200, "pending", "ABCD-EFGH"})
    seen.body.should_not contain("device-secret")
    built.portal.approve = true
    50.times { break if board.get.try(&.status) == "connected"; sleep 20.milliseconds }
    ApiSpec.get("/api/v1/settings/licence/reconnect", headers: SettingsSpec.admin, on: other.server)["status"].as_s.should eq("connected")
    finish = AccessSpec.audit.events.find! { |e| e.action == "licence.reconnect.finish" }
    {finish.actor, finish.outcome, finish.detail}.should eq({"admin@example.com", "success", "connected"})
  end

  it "counts a value as pending only when it really differs from the one the process started with" do
    built = SettingsSpec.build(file: {"DATABASE_URL" => SettingsSpec::DB_URL, "REDIS_TLS" => "true"}, started: {"REDIS_TLS" => "True"})
    listed = ApiSpec.get("/api/v1/settings", headers: SettingsSpec.admin, on: built.server)
    SettingsSpec.item(listed, "REDIS_TLS")["pending_restart"].as_bool.should be_false
    listed["boot_id"].as_s.should eq(JoobQUI::Settings::Admin::BOOT_ID)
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
      stop.stop
    end
  end
end

# The audit-streaming destination (`JOOBQUI_SIEM_URL`, `JOOBQUI_SIEM_TOKEN`) is an Enterprise setting: the licence is read
# live (`Api::Server.new(enterprise: -> Bool)`), on each call, so an upgrade or a downgrade applies without a restart.
module SiemSpec
  URL   = "https://siem.example.test/ingest"
  TOKEN = "s3cret-token-value"

  class Licence
    property enterprise = true
  end

  OTHER_URL = "https://other.example.test/ingest"

  # Names resolve without asking DNS: "localhost" and literal addresses to themselves, any other name to a public address.
  def self.resolver : JoobQUI::Api::Notifications::Egress::Resolver
    ->(host : String) do
      address = host == "localhost" ? "127.0.0.1" : (host.matches?(/\A[\d.]+\z/) ? host : "93.184.216.34")
      [Socket::IPAddress.new(address, 0)]
    end
  end

  # The server whose licence is `licence`; its address check resolves through `resolver`. It reads
  # JOOBQUI_ALLOW_PRIVATE_WEBHOOKS when it is built, like every `Egress.new`.
  def self.build(licence : Licence, resolver : JoobQUI::Api::Notifications::Egress::Resolver = self.resolver) : SettingsSpec::Built
    SettingsSpec.build(enterprise: -> { licence.enterprise }, egress: JoobQUI::Api::Notifications::Egress.new(resolver: resolver))
  end

  def self.both : Hash(String, String)
    {"JOOBQUI_SIEM_URL" => URL, "JOOBQUI_SIEM_TOKEN" => TOKEN}
  end

  def self.with_private_webhooks(&)
    previous = ENV["JOOBQUI_ALLOW_PRIVATE_WEBHOOKS"]?
    ENV["JOOBQUI_ALLOW_PRIVATE_WEBHOOKS"] = "true"
    yield
  ensure
    previous ? (ENV["JOOBQUI_ALLOW_PRIVATE_WEBHOOKS"] = previous) : ENV.delete("JOOBQUI_ALLOW_PRIVATE_WEBHOOKS")
  end

  def self.stored(built : SettingsSpec::Built, name : String) : String?
    built.store.rows.find { |row| row.name == name }.try(&.value)
  end

  def self.settings_events : Array(JoobQUI::Api::AuditEvent)
    AccessSpec.audit.events.select { |event| event.action == "settings.update" }
  end
end

describe "the audit streaming settings" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  after_each { JoobQUI::Settings::Live.reset }

  it "reports the siem_streaming capability from the licence, read on each call" do
    licence = SiemSpec::Licence.new
    built = SiemSpec.build(licence)
    ApiSpec.get("/api/v1/capabilities", on: built.server)["features"]["siem_streaming"].as_bool.should be_true
    licence.enterprise = false
    ApiSpec.get("/api/v1/capabilities", on: built.server)["features"]["siem_streaming"].as_bool.should be_false
    licence.enterprise = true
    ApiSpec.get("/api/v1/capabilities", on: built.server)["features"]["siem_streaming"].as_bool.should be_true
  end

  it "is false in the capabilities of a server built with the default licence check" do
    ApiSpec.get("/api/v1/capabilities", on: SettingsSpec.build.server)["features"]["siem_streaming"].as_bool.should be_false
  end

  it "lets an Enterprise admin set both, shows the token as set and never its value, and audits the intent by name only" do
    built = SiemSpec.build(SiemSpec::Licence.new)
    saved = SettingsSpec.put(built, SiemSpec.both)
    saved.status.should eq(200)
    saved.body.should_not contain(SiemSpec::TOKEN)
    token = SettingsSpec.item(saved, "JOOBQUI_SIEM_TOKEN")
    {token["secret"].as_bool, token["set"].as_bool, token["value"].raw}.should eq({true, true, nil})
    SettingsSpec.item(saved, "JOOBQUI_SIEM_URL")["value"].as_s.should eq(SiemSpec::URL)

    listed = ApiSpec.get("/api/v1/settings", headers: SettingsSpec.admin, on: built.server)
    SettingsSpec.item(listed, "JOOBQUI_SIEM_TOKEN")["set"].as_bool.should be_true
    listed.body.should_not contain(SiemSpec::TOKEN)

    rows = built.store.rows.to_h { |row| {row.name, row.value} }
    rows["JOOBQUI_SIEM_TOKEN"].should_not contain(SiemSpec::TOKEN)
    SettingsSpec::SEALER.open(rows["JOOBQUI_SIEM_TOKEN"], "setting:JOOBQUI_SIEM_TOKEN").should eq(SiemSpec::TOKEN)

    events = SiemSpec.settings_events
    events.map(&.outcome).should eq(%w[pending success])
    events.each { |event| event.target.should eq("JOOBQUI_SIEM_TOKEN, JOOBQUI_SIEM_URL") }
    AccessSpec.audit.events.map(&.to_json).join.should_not contain(SiemSpec::TOKEN)
    AccessSpec.audit.events.map(&.to_json).join.should_not contain(SiemSpec::URL)
  end

  it "refuses both values without an Enterprise licence: 403 enterprise_required, nothing saved, no value audited" do
    licence = SiemSpec::Licence.new
    licence.enterprise = false
    built = SiemSpec.build(licence)
    refused = SettingsSpec.put(built, SiemSpec.both)
    {refused.status, refused["error"]["code"].as_s}.should eq({403, "enterprise_required"})
    refused.body.should_not contain(SiemSpec::TOKEN)
    built.store.rows.map(&.name).should_not contain("JOOBQUI_SIEM_URL")
    built.store.rows.map(&.name).should_not contain("JOOBQUI_SIEM_TOKEN")
    built.probe.notified.should eq(0)
    AccessSpec.audit.events.map(&.to_json).join.should_not contain(SiemSpec::TOKEN)
    AccessSpec.audit.events.map(&.to_json).join.should_not contain(SiemSpec::URL)
  end

  it "refuses one value without an Enterprise licence" do
    licence = SiemSpec::Licence.new
    licence.enterprise = false
    built = SiemSpec.build(licence)
    {"JOOBQUI_SIEM_URL" => SiemSpec::URL, "JOOBQUI_SIEM_TOKEN" => SiemSpec::TOKEN}.each do |name, value|
      refused = SettingsSpec.put(built, {name => value})
      {refused.status, refused["error"]["code"].as_s}.should eq({403, "enterprise_required"})
    end
    built.store.rows.map(&.name).should be_empty
  end

  it "lets an admin clear both after a downgrade, and refuses clearing only one" do
    licence = SiemSpec::Licence.new
    built = SiemSpec.build(licence)
    SettingsSpec.put(built, SiemSpec.both).status.should eq(200)

    licence.enterprise = false
    ApiSpec.get("/api/v1/capabilities", on: built.server)["features"]["siem_streaming"].as_bool.should be_false
    one = SettingsSpec.put(built, {"JOOBQUI_SIEM_TOKEN" => nil})
    {one.status, one["error"]["code"].as_s}.should eq({403, "enterprise_required"})
    built.store.rows.map(&.name).should contain("JOOBQUI_SIEM_TOKEN")

    cleared = SettingsSpec.put(built, {"JOOBQUI_SIEM_URL" => nil, "JOOBQUI_SIEM_TOKEN" => nil})
    cleared.status.should eq(200)
    SettingsSpec.item(cleared, "JOOBQUI_SIEM_TOKEN")["set"].as_bool.should be_false
    built.store.rows.map(&.name).should_not contain("JOOBQUI_SIEM_URL")
    built.store.rows.map(&.name).should_not contain("JOOBQUI_SIEM_TOKEN")
  end

  it "refuses changing only the URL: the saved token must be entered again in the same change" do
    built = SiemSpec.build(SiemSpec::Licence.new)
    SettingsSpec.put(built, SiemSpec.both).status.should eq(200)
    sealed = SiemSpec.stored(built, "JOOBQUI_SIEM_TOKEN")

    refused = SettingsSpec.put(built, {"JOOBQUI_SIEM_URL" => SiemSpec::OTHER_URL})
    refused.status.should eq(422)
    refused["error"]["code"].as_s.should eq("invalid_settings")
    refused["error"]["details"]["fields"]["JOOBQUI_SIEM_TOKEN"].as_s.should contain("must be entered again in the same change")
    SiemSpec.stored(built, "JOOBQUI_SIEM_URL").should eq(SiemSpec::URL)
    SiemSpec.stored(built, "JOOBQUI_SIEM_TOKEN").should eq(sealed)
    refused.body.should_not contain(SiemSpec::TOKEN)
    SettingsSpec.item(ApiSpec.get("/api/v1/settings", headers: SettingsSpec.admin, on: built.server), "JOOBQUI_SIEM_URL")["value"].as_s.should eq(SiemSpec::URL)
  end

  it "accepts a new URL with the token, a new token alone, and the same URL again" do
    built = SiemSpec.build(SiemSpec::Licence.new)
    SettingsSpec.put(built, SiemSpec.both).status.should eq(200)

    SettingsSpec.put(built, {"JOOBQUI_SIEM_URL" => SiemSpec::URL}).status.should eq(200)

    moved = SettingsSpec.put(built, {"JOOBQUI_SIEM_URL" => SiemSpec::OTHER_URL, "JOOBQUI_SIEM_TOKEN" => "another-token-value"})
    moved.status.should eq(200)
    SiemSpec.stored(built, "JOOBQUI_SIEM_URL").should eq(SiemSpec::OTHER_URL)

    SettingsSpec.put(built, {"JOOBQUI_SIEM_TOKEN" => "third-token-value"}).status.should eq(200)
    SiemSpec.stored(built, "JOOBQUI_SIEM_URL").should eq(SiemSpec::OTHER_URL)
    SettingsSpec::SEALER.open(SiemSpec.stored(built, "JOOBQUI_SIEM_TOKEN").not_nil!, "setting:JOOBQUI_SIEM_TOKEN").should eq("third-token-value")
  end

  %w[https://10.0.0.1/ingest https://127.0.0.1/ingest https://localhost/ingest].each do |internal|
    it "refuses #{internal} at save time: 422, nothing saved, the value not audited" do
      built = SiemSpec.build(SiemSpec::Licence.new)
      refused = SettingsSpec.put(built, {"JOOBQUI_SIEM_URL" => internal, "JOOBQUI_SIEM_TOKEN" => SiemSpec::TOKEN})
      refused.status.should eq(422)
      refused["error"]["code"].as_s.should eq("invalid_settings")
      refused["error"]["details"]["fields"]["JOOBQUI_SIEM_URL"].as_s.should contain("inside the network")
      refused.body.should_not contain(SiemSpec::TOKEN)
      built.store.rows.map(&.name).should_not contain("JOOBQUI_SIEM_URL")
      built.store.rows.map(&.name).should_not contain("JOOBQUI_SIEM_TOKEN")
      built.probe.notified.should eq(0)
      AccessSpec.audit.events.map(&.to_json).join.should_not contain(internal.split('/')[2])
    end
  end

  it "accepts an internal address when JOOBQUI_ALLOW_PRIVATE_WEBHOOKS=true (development)" do
    SiemSpec.with_private_webhooks do
      built = SiemSpec.build(SiemSpec::Licence.new)
      saved = SettingsSpec.put(built, {"JOOBQUI_SIEM_URL" => "https://10.0.0.1/ingest", "JOOBQUI_SIEM_TOKEN" => SiemSpec::TOKEN})
      saved.status.should eq(200)
      SiemSpec.stored(built, "JOOBQUI_SIEM_URL").should eq("https://10.0.0.1/ingest")
    end
  end

  it "accepts a public https host (its name resolved by the injected resolver, no DNS)" do
    built = SiemSpec.build(SiemSpec::Licence.new)
    SettingsSpec.put(built, SiemSpec.both).status.should eq(200)
    SiemSpec.stored(built, "JOOBQUI_SIEM_URL").should eq(SiemSpec::URL)
  end

  it "refuses a query string or fragment in the URL: a key there would be stored unsealed and shown in the settings" do
    built = SiemSpec.build(SiemSpec::Licence.new)
    ["#{SiemSpec::URL}?api_key=abc123", "#{SiemSpec::URL}#frag"].each do |url|
      refused = SettingsSpec.put(built, {"JOOBQUI_SIEM_URL" => url, "JOOBQUI_SIEM_TOKEN" => SiemSpec::TOKEN})
      refused.status.should eq(422)
      refused["error"]["details"]["fields"]["JOOBQUI_SIEM_URL"].as_s.should contain("without a query")
      refused.body.should_not contain("abc123")
    end
    built.store.rows.map(&.name).should_not contain("JOOBQUI_SIEM_URL")
  end

  it "refuses credentials in the URL and echoes neither the user nor the password" do
    built = SiemSpec.build(SiemSpec::Licence.new)
    refused = SettingsSpec.put(built, {"JOOBQUI_SIEM_URL" => "https://bob:hunter2@siem.example.test/ingest", "JOOBQUI_SIEM_TOKEN" => SiemSpec::TOKEN})
    refused.status.should eq(422)
    refused.body.should_not contain("hunter2")
    refused.body.should_not contain("bob")
    built.store.rows.map(&.name).should_not contain("JOOBQUI_SIEM_URL")
    AccessSpec.audit.events.map(&.to_json).join.should_not contain("hunter2")
  end

  it "clears the URL without asking the resolver, while the token stays saved" do
    asked = [] of String
    resolver = ->(host : String) do
      asked << host
      [Socket::IPAddress.new("93.184.216.34", 0)]
    end
    built = SiemSpec.build(SiemSpec::Licence.new, resolver)
    SettingsSpec.put(built, SiemSpec.both).status.should eq(200)
    asked.clear

    SettingsSpec.put(built, {"JOOBQUI_SIEM_URL" => nil}).status.should eq(200)
    asked.should be_empty
    SiemSpec.stored(built, "JOOBQUI_SIEM_URL").should be_nil
  end

  it "keeps the settings admin-only: an operator cannot set them, even on an Enterprise server" do
    built = SiemSpec.build(SiemSpec::Licence.new)
    AccessSpec.login(JoobQUI::Api::Role::Operator)
    reply = ApiSpec.call("PUT", "/api/v1/settings", {values: SiemSpec.both}.to_json, headers: {} of String => String, on: built.server)
    {reply.status, reply["error"]["code"].as_s}.should eq({403, "forbidden_role"})
    built.store.rows.map(&.name).should be_empty
  end
end
