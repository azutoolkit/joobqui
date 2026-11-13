require "./route_support"

# A server with in-memory audit log, token store and directory, for the audit, token and user specs (the
# database-backed ones have their own spec).
module AccessSpec
  include JoobQUI::Api

  class_getter audit = MemoryAuditLog.new
  class_getter tokens = MemoryTokenStore.new
  class_getter directory = MemoryDirectory.new
  class_getter join_tokens = WorkerJoin::MemoryStore.new

  # The Settings page of a self-hosted server, on a throwaway data directory (the golden contract and the access specs
  # see its routes; spec/api/server_settings_spec.cr builds its own).
  CHECKED = JoobQUI::Bootstrap::ConnectionCheck::Result.new(false, "Not tested in specs.")

  def self.settings_admin : JoobQUI::Settings::Admin
    dir = File.tempname("joobqui-access-settings")
    JoobQUI::Settings::Admin.new(JoobQUI::Bootstrap::Store.new(dir, {} of String => String), JoobQUI::Settings::MemoryStore.new,
      JoobQUI::Settings::NoSealer.new, env: {} of String => String, operator: Set(String).new, started: {} of String => String?,
      started_license: nil, redis_check: ->(_values : Hash(String, String)) { CHECKED },
      postgres_check: ->(_url : String) { CHECKED }, smtp_check: ->(_values : Hash(String, String), _to : String) { CHECKED })
  end

  # Settings → Workers, with an empty bundle (spec/api/worker_join_spec.cr builds its own).
  def self.worker_join : WorkerJoin::Setup
    WorkerJoin::Setup.new(join_tokens, -> { WorkerJoin::Bundle.build({"REDIS_HOST" => "redis.internal"}, nil, nil) })
  end

  def self.server(archive : WorkflowArchive? = nil, settings : JoobQUI::Settings::Admin? = settings_admin,
                  worker_join : WorkerJoin::Setup? = self.worker_join, enterprise : Proc(Bool)? = nil) : Server
    authenticator = Authenticators.new([
      BearerTokens.new([BearerTokens.hash(ApiSpec::TOKEN)]),
      BearerTokens.parse("#{BearerTokens.hash(ENV_ADMIN)}:admin"),
      StoredTokens.new(tokens),
      SessionCookie.new(-> { ApiSpec.browser.user.try { |name| Principal.new(name, cookie: true, role: ApiSpec.browser.role, account_id: account_id) } }),
    ] of Authenticator)
    # `Server#initialize` takes `enterprise : -> Bool` once the SIEM gate exists; until then the argument is left out.
    {% if Server.methods.any? { |m| m.name == "initialize" && m.args.any? { |a| a.name == "enterprise" } } %}
      Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials, StaticQueues.new({"default" => 4}), ApiSpec.store,
        sign_up: SignUp::Open, audit: audit, tokens: tokens, directory: directory, archive: archive, settings: settings,
        worker_join: worker_join, enterprise: enterprise || -> { false })
    {% else %}
      Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials, StaticQueues.new({"default" => 4}), ApiSpec.store,
        sign_up: SignUp::Open, audit: audit, tokens: tokens, directory: directory, archive: archive, settings: settings,
        worker_join: worker_join)
    {% end %}
  end

  # Replaces the server with one whose workflow archive is the given one (the in-memory audit log stays).
  def self.use_archive(archive : WorkflowArchive?) : Server
    @@api = server(archive)
  end

  class_getter api : Server { server }

  # An environment token that is an admin (`JOOBQUI_API_TOKENS=<hash>:admin`).
  ENV_ADMIN = "spec-env-admin-token"

  # The account the signed-in browser belongs to (what a session's principal carries).
  class_property account_id : Int64? = nil

  def self.reset : Nil
    ApiSpec.reset
    @@account_id = nil
    @@audit = MemoryAuditLog.new
    @@tokens = MemoryTokenStore.new
    @@directory = MemoryDirectory.new
    @@join_tokens = WorkerJoin::MemoryStore.new
    @@api = server
  end

  def self.login(role : Role) : Hash(String, String)
    ApiSpec.browser.user = "#{role.wire}@example.com"
    ApiSpec.browser.role = role
    {} of String => String
  end

  def self.get(path : String, headers = {} of String => String) : ApiSpec::Reply
    ApiSpec.get(path, headers: headers, on: api)
  end

  def self.send(method : String, path : String, body = nil, headers = {} of String => String) : ApiSpec::Reply
    ApiSpec.call(method, path, body.try(&.to_json), headers: headers, on: api)
  end
end
