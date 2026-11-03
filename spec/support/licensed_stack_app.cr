# Test-only engine/browser harness. Not a shard target and never copied into the
# production image. The sole test double is the remote SaaS identity provider;
# LicensedGate/Authenticator, APIs, PostgreSQL, Redis and workers remain real.
{% unless flag?(:e2e_fixture) %}
  {% raise "Build this test harness only with -De2e_fixture" %}
{% end %}
require "../../src/joobqui"
require "../../config/initializers/api"
require "../../src/handlers/licensed_gate"

module StackLicenseFixture
  class Identity < JoobQUI::Licensing::RemoteIdentity
    getter organization_id = UUID.new("11111111-1111-4111-8111-111111111111")
    getter deployment_id = UUID.new("22222222-2222-4222-8222-222222222222")
    @sessions = {} of String => Int64
    @lock = Mutex.new

    def initialize(@api_token : String); end

    def login(user : String, password : String) : String?
      return nil unless user == ENV["E2E_USER"] && Crypto::Subtle.constant_time_compare(password, ENV["E2E_PASSWORD"])
      token = Random::Secure.hex(32)
      @lock.synchronize { @sessions[token] = (Time.utc + 1.hour).to_unix }
      token
    end

    def exchange(code : String, verifier : String) : String
      raise JoobQUI::Licensing::Failure.new(403, "login_denied")
    end

    def identity(token : String) : JoobQUI::Licensing::Identity?
      expires = token == @api_token ? (Time.utc + 1.hour).to_unix : @lock.synchronize { @sessions[token]? }
      return nil unless expires && expires > Time.utc.to_unix
      JoobQUI::Licensing::Identity.new("42", organization_id, deployment_id, "E2E SaaS fixture", "admin", expires)
    end

    def revoke(token : String) : Nil
      @lock.synchronize { @sessions.delete(token) }
      nil
    end
  end

  class ProviderCompletion
    include HTTP::Handler

    def initialize(@identity : Identity); end

    def call(context : HTTP::Server::Context)
      return call_next(context) unless context.request.path == "/__e2e/saas/session"
      context.response.content_type = "application/json"
      context.response.headers["Cache-Control"] = "no-store"
      unless context.request.method == "POST" && context.request.headers["X-Requested-With"]? == "joobqui-e2e"
        context.response.status_code = 403
        return context.response.print "{}"
      end
      text = context.request.body.try(&.gets(4097)) || ""
      raise ArgumentError.new if text.bytesize > 4096
      body = JSON.parse(text)
      token = @identity.login(body["user"].as_s, body["password"].as_s)
      unless token
        context.response.status_code = 401
        return context.response.print %({"error":"invalid credentials"})
      end
      # HTTP is confined to the loopback browser fixture. Production callback
      # cookies are still Secure and are covered by the licensed deployment tests.
      context.response.cookies << HTTP::Cookie.new("joobqui.saas", token, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, path: "/")
      context.response.print "{}"
    rescue JSON::ParseException | TypeCastError | KeyError | ArgumentError
      context.response.status_code = 400
      context.response.print "{}"
    end
  end
end

JoobQUI.boot_checks!
JoobQUI::Boot.retry("applying the database migrations") { JoobQUI.migrate! }
identity = StackLicenseFixture::Identity.new(ENV["E2E_TOKEN"])
settings = JoobQUI::Licensing::Settings.new("https://issuer.example", "https://localhost", identity.organization_id, identity.deployment_id, "b" * 64)
auth = JoobQUI::Licensing::LicensedAuthenticator.new(identity)
api = JoobQUI.api_server(auth, shared_saas_identity: true).start
stack = JoobQUI.handler_stack(api,
  request_log: JoobQUI::Licensing::SafeRequestLog.new,
  before_console: JoobQUI::Licensing::LicensedGate.new(settings, identity, auth),
  outermost: StackLicenseFixture::ProviderCompletion.new(identity))
JoobQUI.start stack
exit 3 unless JoobQUI::Shutdown.run(JoobQUI::Shutdown.steps(-> { api.stop }))
