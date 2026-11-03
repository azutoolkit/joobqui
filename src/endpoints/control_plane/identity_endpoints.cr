require "azu"
require "../../responses/control_plane/json_response"
require "../../requests/control_plane/identity_requests"
require "../../requests/control_plane/auth_requests"
require "../../services/control_plane/identity_federation"
require "../../services/control_plane/identity_recovery"
require "../../services/control_plane/identity_mfa"

module JoobQUI::ControlPlane
  RECOVERY_PATHS = %w[/auth/accounts /auth/password/forgot /auth/password/reset /auth/email/resend /auth/email/verify /reset /verify]

  module IdentityMfaAccess
    private def require_human_mfa_principal! : Principal
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "human_session_required") unless user.kind == "human" && header["Authorization"]?.to_s.empty?
      user
    end
  end

  module IdentityClientAdminAccess
    private def require_client_admin!(limits : RateLimiter) : Principal
      user = principal.as?(Principal) || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "human_session_required") unless user.kind == "human"
      raise ApiFailure.new(403, "admin_required") unless user.has_role?(:admin) && user.environment_id.nil?
      raise ApiFailure.new(429, "rate_limited") unless limits.allow?("clients:#{user.organization_id}", 30)
      user
    end
  end

  struct IdentityCapabilitiesEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    def initialize(
      @identity : Identity::Runtime,
      @mfa : IdentityMfa? = nil,
      @federation : IdentityFederation? = nil,
      @recovery : IdentityRecovery? = nil,
    )
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      JsonResponse.new({
        sign_up:                 @recovery.try(&.signup) ? "open" : "closed",
        sso:                     {enabled: @federation.try(&.enabled?) || false, name: "Single sign-on", only: false},
        recovery:                @recovery.try(&.enabled?) || false,
        mfa:                     !@mfa.nil?,
        access_credential_login: @identity.settings.mode == "dual",
      }.to_json)
    end
  end

  struct IdentityOidcEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    def initialize(@federation : IdentityFederation? = nil)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      service = @federation || raise ApiFailure.new(503, "sso_unavailable")
      service.call(context)
      halt!(context.response.status_code)
    end
  end

  struct IdentityRecoveryEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    def initialize(@recovery : IdentityRecovery? = nil)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      service = @recovery || raise ApiFailure.new(503, "recovery_unavailable")
      service.call(context)
      halt!(context.response.status_code)
    end
  end

  struct IdentityMfaStatusEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)
    include IdentityMfaAccess

    def initialize(@mfa : IdentityMfa? = nil)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = require_human_mfa_principal!
      service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
      JsonResponse.new(service.status(user.account_id))
    end
  end

  struct IdentityMfaSetupEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)
    include IdentityMfaAccess

    def initialize(@mfa : IdentityMfa? = nil)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = require_human_mfa_principal!
      service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
      JSON.parse(RequestBoundedBody.read(context, "application/json", 4096))
      JsonResponse.new(service.setup(user.account_id))
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_mfa_request")
    end
  end

  struct IdentityMfaEnableEndpoint
    include Azu::Endpoint(IdentityMfaCodeRequest, JsonResponse)
    include IdentityMfaAccess

    def initialize(@mfa : IdentityMfa? = nil, @login : PasswordLogin? = nil)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = require_human_mfa_principal!
      service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
      req = IdentityMfaCodeRequest.from_context(context)
      codes = service.enable(user.account_id, req.code)
      cookie, _ = @login.not_nil!.finish(user.account_id, user.organization_id.to_s, mfa_verified: true)
      cookies HTTP::Cookie.new("joobqui.control_session", cookie, path: "/", secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, max_age: 1.hour)
      JsonResponse.new(codes)
    end
  end

  struct IdentityMfaRecoveryCodesEndpoint
    include Azu::Endpoint(IdentityMfaCodeRequest, JsonResponse)
    include IdentityMfaAccess

    def initialize(@mfa : IdentityMfa? = nil)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = require_human_mfa_principal!
      service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
      req = IdentityMfaCodeRequest.from_context(context)
      JsonResponse.new(service.regenerate(user.account_id, req.code))
    end
  end

  struct IdentityMfaDisableEndpoint
    include Azu::Endpoint(IdentityMfaCodeRequest, JsonResponse)
    include IdentityMfaAccess

    def initialize(@mfa : IdentityMfa? = nil)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = require_human_mfa_principal!
      service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
      req = IdentityMfaCodeRequest.from_context(context, require_password: true)
      service.disable(user.account_id, req.password.not_nil!, req.code)
      JsonResponse.new("{}")
    end
  end

  struct IdentityClientsListEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)
    include IdentityClientAdminAccess

    def initialize(@db : DB::Database, @limits : RateLimiter)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = require_client_admin!(@limits)
      rows = @db.query_all("SELECT id,name,account_id,environment_id,scopes,revision,revoked_at FROM authly_clients WHERE organization_id=$1 ORDER BY created_at DESC LIMIT 100", user.organization_id) do |r|
        {id: r.read(UUID), name: r.read(String), account_id: r.read(Int64?), environment_id: r.read(UUID?), scopes: r.read(String), revision: r.read(Int64), revoked_at: r.read(Time?)}
      end
      JsonResponse.new({clients: rows}.to_json)
    end
  end

  struct IdentityClientCreateEndpoint
    include Azu::Endpoint(IdentityClientCreateRequest, JsonResponse)
    include IdentityClientAdminAccess

    def initialize(@identity : Identity::Runtime, @limits : RateLimiter)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = require_client_admin!(@limits)
      req = IdentityClientCreateRequest.from_context(context)
      client, secret = @identity.clients.create(req.name, user.organization_id, user.account_id, req.environment_uuid, req.scopes, user.account_id)
      JsonResponse.new(
        {client_id: client.id, client_secret: secret, scopes: client.scopes, token_url: "#{@identity.settings.issuer}/oauth/token"}.to_json,
        status: 201,
      )
    rescue ArgumentError | JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_client_request")
    end
  end

  struct IdentityClientRotateEndpoint
    include Azu::Endpoint(IdentityClientIdRequest, JsonResponse)
    include IdentityClientAdminAccess

    def initialize(@identity : Identity::Runtime, @limits : RateLimiter)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = require_client_admin!(@limits)
      raw_id = params.path["id"]? || /\A\/v1\/tenant\/security\/clients\/([0-9a-fA-F-]{36})\/rotate\z/.match(context.request.path).try(&.[1]) || raise ApiFailure.new(422, "invalid_client_request")
      id = UUID.new(raw_id)
      JsonResponse.new({client_id: id, client_secret: @identity.clients.rotate(id, user.organization_id, user.account_id)}.to_json)
    rescue ArgumentError
      raise ApiFailure.new(422, "invalid_client_request")
    end
  end

  struct IdentityClientRevokeEndpoint
    include Azu::Endpoint(IdentityClientIdRequest, JsonResponse)
    include IdentityClientAdminAccess

    def initialize(@identity : Identity::Runtime, @limits : RateLimiter)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      user = require_client_admin!(@limits)
      raw_id = params.path["id"]? || /\A\/v1\/tenant\/security\/clients\/([0-9a-fA-F-]{36})\z/.match(context.request.path).try(&.[1]) || raise ApiFailure.new(422, "invalid_client_request")
      id = UUID.new(raw_id)
      @identity.clients.revoke(id, user.organization_id, user.account_id)
      JsonResponse.new("{}")
    rescue ArgumentError
      raise ApiFailure.new(422, "invalid_client_request")
    end
  end

  def self.register_identity(
    app : Azu::App,
    db : DB::Database,
    identity : Identity::Runtime,
    limits : RateLimiter,
    mfa : IdentityMfa? = nil,
    login : PasswordLogin? = nil,
    federation : IdentityFederation? = nil,
    recovery : IdentityRecovery? = nil,
  ) : Nil
    app.router.mount_authly
    app.router.get "/auth/capabilities", IdentityCapabilitiesEndpoint.new(identity, mfa, federation, recovery), public: true
    app.router.get "/auth/oidc/start", IdentityOidcEndpoint.new(federation), public: true
    app.router.get "/auth/oidc/callback", IdentityOidcEndpoint.new(federation), public: true
    RECOVERY_PATHS.each do |path|
      app.router.post path, IdentityRecoveryEndpoint.new(recovery), public: true
    end
    app.router.get "/auth/mfa", IdentityMfaStatusEndpoint.new(mfa), enrolment_exempt: true
    app.router.post "/auth/mfa/setup", IdentityMfaSetupEndpoint.new(mfa), enrolment_exempt: true
    app.router.post "/auth/mfa/enable", IdentityMfaEnableEndpoint.new(mfa, login), enrolment_exempt: true
    app.router.post "/auth/mfa/recovery-codes", IdentityMfaRecoveryCodesEndpoint.new(mfa)
    app.router.post "/auth/mfa/disable", IdentityMfaDisableEndpoint.new(mfa)
    app.router.get "/v1/tenant/security/clients", IdentityClientsListEndpoint.new(db, limits)
    app.router.post "/v1/tenant/security/clients", IdentityClientCreateEndpoint.new(identity, limits)
    app.router.post "/v1/tenant/security/clients/:id/rotate", IdentityClientRotateEndpoint.new(identity, limits)
    app.router.delete "/v1/tenant/security/clients/:id", IdentityClientRevokeEndpoint.new(identity, limits)
  end

  class PasswordLoginEndpoint
    include Azu::Endpoint(PasswordLoginRequest, JsonResponse)

    def initialize(@service : PasswordLogin, @mfa : IdentityMfa? = nil); end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      raise ApiFailure.new(403, "csrf_required") unless header["X-Requested-With"]? == "joobqui"
      raise ApiFailure.new(415, "unsupported_media_type") unless header["Content-Type"]?.to_s.split(';')[0] == "application/json"
      text = IO::Memory.new
      context.request.body.try { |io| IO.copy(io, text, 4097) }
      raise ApiFailure.new(413, "request_too_large") if text.size > 4096
      body = JSON.parse(text.to_s)
      raise ApiFailure.new(422, "invalid_login_request") unless (body.as_h.keys - (context.request.path == "/auth/login/mfa" ? %w[challenge code] : %w[email password organization_id])).empty?
      peer = context.request.remote_address.as?(Socket::IPAddress).try(&.address) || "unknown"
      cookie, response = if context.request.path == "/auth/login/mfa"
                           service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
                           account, organization = service.complete(body["challenge"].as_s == "browser" ? cookies["joobqui.mfa_challenge"]?.try(&.value).to_s : body["challenge"].as_s, body["code"].as_s, peer)
                           @service.finish(account, organization, mfa_verified: true)
                         else
                           @service.call(body["email"].as_s, body["password"].as_s, body["organization_id"]?.try(&.as_s), peer)
                         end
      cookies HTTP::Cookie.new("joobqui.control_session", cookie, path: "/", secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, max_age: 1.hour)
      JsonResponse.new(response)
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_login_request")
    end
  end

  class LegacyCapabilitiesEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      JsonResponse.new({sign_up: "closed", sso: {enabled: false, name: "Single sign-on", only: false}, recovery: false, mfa: false, access_credential_login: true}.to_json)
    end
  end
end
