require "azu"
require "../../../config/initializers/cookies"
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
      JsonResponse.new(
        Views::Capabilities.new(
          sign_up: @recovery.try(&.signup) ? "open" : "closed",
          sso: Views::CapabilitiesSso.new(enabled: @federation.try(&.enabled?) || false),
          recovery: @recovery.try(&.enabled?) || false,
          mfa: !@mfa.nil?,
          access_credential_login: @identity.settings.mode == "dual",
        )
      )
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
      cookies JoobQUI::SessionCookies.control_session(cookie)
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
      JsonResponse.empty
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
      rows = Records::AuthlyClient.on(@db).where(organization_id: user.organization_id.to_s).order(created_at: :desc).limit(100).all.map do |r|
        Views::ClientItem.new(
          id: r.id!,
          name: r.name,
          account_id: r.account_id,
          environment_id: r.environment_id,
          scopes: r.scopes,
          revision: r.revision,
          revoked_at: r.revoked_at,
        )
      end
      JsonResponse.new(Views::ClientList.new(rows))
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
        Views::ClientCreated.new(
          client_id: client.id,
          client_secret: secret,
          scopes: client.scopes,
          token_url: "#{@identity.settings.issuer}/oauth/token",
        ),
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
      req = IdentityClientIdRequest.from_path(params.path["id"]? || /\A\/v1\/tenant\/security\/clients\/([0-9a-fA-F-]{36})\/rotate\z/.match(context.request.path).try(&.[1]))
      id = req.client_uuid
      JsonResponse.new(Views::ClientRotated.new(client_id: id, client_secret: @identity.clients.rotate(id, user.organization_id, user.account_id)))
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
      req = IdentityClientIdRequest.from_path(params.path["id"]? || /\A\/v1\/tenant\/security\/clients\/([0-9a-fA-F-]{36})\z/.match(context.request.path).try(&.[1]))
      @identity.clients.revoke(req.client_uuid, user.organization_id, user.account_id)
      JsonResponse.empty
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
      peer = context.request.remote_address.as?(Socket::IPAddress).try(&.address) || "unknown"
      cookie, response = if context.request.path == "/auth/login/mfa"
                           mfa_req = MfaLoginChallengeRequest.from_context(context)
                           service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
                           challenge = mfa_req.challenge == "browser" ? cookies[JoobQUI::SessionCookies::MFA_CHALLENGE_COOKIE]?.try(&.value).to_s : mfa_req.challenge
                           account, organization = service.complete(challenge, mfa_req.code, peer)
                           @service.finish(account, organization, mfa_verified: true)
                         else
                           login_req = PasswordLoginRequest.from_context(context)
                           @service.call(login_req.email, login_req.password, login_req.organization_id, peer)
                         end
      cookies JoobQUI::SessionCookies.control_session(cookie)
      JsonResponse.new(response)
    end
  end

  class LegacyCapabilitiesEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      JsonResponse.new(
        Views::Capabilities.new(
          sign_up: "closed",
          sso: Views::CapabilitiesSso.new(enabled: false),
          recovery: false,
          mfa: false,
          access_credential_login: true,
        )
      )
    end
  end
end
