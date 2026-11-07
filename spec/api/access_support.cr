require "./route_support"

# A server with in-memory audit log, token store and directory, for the audit, token and user specs (the
# database-backed ones have their own spec).
module AccessSpec
  include JoobQUI::Api

  class_getter audit = MemoryAuditLog.new
  class_getter tokens = MemoryTokenStore.new
  class_getter directory = MemoryDirectory.new

  def self.server(archive : WorkflowArchive? = nil, workflow_engine : Bool = false) : Server
    authenticator = Authenticators.new([
      BearerTokens.new([BearerTokens.hash(ApiSpec::TOKEN)]),
      BearerTokens.parse("#{BearerTokens.hash(ENV_ADMIN)}:admin"),
      StoredTokens.new(tokens),
      SessionCookie.new(-> { ApiSpec.browser.user.try { |name| Principal.new(name, cookie: true, role: ApiSpec.browser.role, account_id: account_id) } }),
    ] of Authenticator)
    Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials, StaticQueues.new({"default" => 4}), ApiSpec.store,
      sign_up: SignUp::Open, audit: audit, tokens: tokens, directory: directory, archive: archive, workflow_engine: workflow_engine)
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
