require "../../requests/control_plane/licensing_requests"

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
    include Azu::Endpoint(Azu::Request, Json(Views::Capabilities))

    get "/auth/capabilities"
    public!
    summary "Identity and authentication capabilities"

    def initialize(
      @identity : Identity::Runtime?,
      @mfa : IdentityMfa? = nil,
      @federation : IdentityFederation? = nil,
      @recovery : IdentityRecovery? = nil,
    )
    end

    def call : Json(Views::Capabilities)
      Json(Views::Capabilities).new(
        Views::Capabilities.new(
          sign_up: @recovery.try(&.signup) ? "open" : "closed",
          sso: Views::CapabilitiesSso.new(enabled: @federation.try(&.enabled?) || false),
          recovery: @recovery.try(&.enabled?) || false,
          mfa: !@mfa.nil?,
          access_credential_login: @identity.not_nil!.settings.mode == "dual",
        )
      )
    end
  end

  struct IdentityOidcStartEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    get "/auth/oidc/start"
    public!
    summary "Start OIDC federation login"
    success_status 302

    def initialize(@federation : IdentityFederation?)
    end

    def call : JsonResponse
      service = @federation || raise ApiFailure.new(503, "sso_unavailable")
      service.call(context)
    end
  end

  struct IdentityOidcCallbackEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    get "/auth/oidc/callback"
    public!
    summary "Handle OIDC federation callback"
    success_status 302

    def initialize(@federation : IdentityFederation?)
    end

    def call : JsonResponse
      service = @federation || raise ApiFailure.new(503, "sso_unavailable")
      service.call(context)
    end
  end

  alias IdentityOidcEndpoint = IdentityOidcStartEndpoint

  struct IdentityRecoveryEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::EmptyObject))

    {% for path in RECOVERY_PATHS %}
      post {{ path }}
    {% end %}
    public!
    summary "Account registration, password reset, and email verification"

    def initialize(@recovery : IdentityRecovery?)
    end

    def call : Json(Views::EmptyObject)
      service = @recovery || raise ApiFailure.new(503, "recovery_unavailable")
      Json(Views::EmptyObject).new(service.call(context))
    end
  end

  struct IdentityMfaStatusEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::MfaStatus))
    include IdentityMfaAccess

    get "/auth/mfa"
    require_role :viewer
    require_scopes "console:read"
    enrolment_exempt!
    summary "Read MFA enrollment status for the active human account"

    def initialize(@mfa : IdentityMfa?)
    end

    def call : Json(Views::MfaStatus)
      user = require_human_mfa_principal!
      service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
      Json(Views::MfaStatus).new(service.status(user.account_id))
    end
  end

  struct IdentityMfaSetupEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::MfaSetup))
    include IdentityMfaAccess

    post "/auth/mfa/setup"
    require_role :viewer
    require_scopes "console:write"
    enrolment_exempt!
    audit!
    summary "Generate a new TOTP secret for MFA enrollment"

    def initialize(@mfa : IdentityMfa?)
    end

    def call : Json(Views::MfaSetup)
      user = require_human_mfa_principal!
      service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
      JSON.parse(RequestBoundedBody.read(context, "application/json", 4096, pre_read: @params.try(&.json)))
      Json(Views::MfaSetup).new(service.setup(user.account_id))
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_mfa_request")
    end
  end

  struct IdentityMfaEnableEndpoint
    include Azu::Endpoint(IdentityMfaCodeRequest, Json(Views::MfaRecoveryCodes))
    include IdentityMfaAccess

    post "/auth/mfa/enable"
    require_role :viewer
    require_scopes "console:write"
    enrolment_exempt!
    audit! critical: true
    summary "Verify TOTP code, enable MFA, and issue recovery codes"

    def initialize(@mfa : IdentityMfa?, @login : PasswordLogin? = nil)
    end

    def call : Json(Views::MfaRecoveryCodes)
      user = require_human_mfa_principal!
      service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
      req = IdentityMfaCodeRequest.from_context(context, pre_read: @params.try(&.json))
      codes = service.enable(user.account_id, req.code)
      cookie, _ = @login.not_nil!.finish(user.account_id, user.organization_id.to_s, mfa_verified: true)
      cookies JoobQUI::SessionCookies.control_session(cookie)
      Json(Views::MfaRecoveryCodes).new(codes)
    end
  end

  struct IdentityMfaRecoveryCodesEndpoint
    include Azu::Endpoint(IdentityMfaCodeRequest, Json(Views::MfaRecoveryCodes))
    include IdentityMfaAccess

    post "/auth/mfa/recovery-codes"
    require_role :viewer
    require_scopes "console:write"
    enrolment_exempt!
    audit! critical: true
    summary "Regenerate MFA recovery codes"

    def initialize(@mfa : IdentityMfa?)
    end

    def call : Json(Views::MfaRecoveryCodes)
      user = require_human_mfa_principal!
      service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
      req = IdentityMfaCodeRequest.from_context(context, pre_read: @params.try(&.json))
      Json(Views::MfaRecoveryCodes).new(service.regenerate(user.account_id, req.code))
    end
  end

  struct IdentityMfaDisableEndpoint
    include Azu::Endpoint(IdentityMfaCodeRequest, Json(Views::EmptyObject))
    include IdentityMfaAccess

    post "/auth/mfa/disable"
    require_role :viewer
    require_scopes "console:write"
    audit! critical: true
    summary "Disable MFA on the active human account"

    def initialize(@mfa : IdentityMfa?)
    end

    def call : Json(Views::EmptyObject)
      user = require_human_mfa_principal!
      service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
      req = IdentityMfaCodeRequest.from_context(context, require_password: true, pre_read: @params.try(&.json))
      service.disable(user.account_id, req.password.not_nil!, req.code)
      Json(Views::EmptyObject).empty
    end
  end

  struct IdentityClientsListEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::ClientList))
    include IdentityClientAdminAccess

    get "/v1/tenant/security/clients"
    get "/auth/clients"
    require_role :admin
    require_scopes "console:read"
    summary "List OAuth2 machine clients for the organization"

    def initialize(@db : DB::Database?, @limits : RateLimiter?)
    end

    def call : Json(Views::ClientList)
      user = require_client_admin!(@limits.not_nil!)
      rows = Records::AuthlyClient.on(@db.not_nil!).where(organization_id: user.organization_id.to_s).order(created_at: :desc).limit(100).all.map do |r|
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
      Json(Views::ClientList).new(Views::ClientList.new(rows))
    end
  end

  struct IdentityClientCreateEndpoint
    include Azu::Endpoint(IdentityClientCreateRequest, Json(Views::ClientCreated))
    include IdentityClientAdminAccess

    post "/v1/tenant/security/clients"
    post "/auth/clients"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Create an OAuth2 machine client"
    success_status 201

    def initialize(@identity : Identity::Runtime?, @limits : RateLimiter?)
    end

    def call : Json(Views::ClientCreated)
      user = require_client_admin!(@limits.not_nil!)
      identity = @identity.not_nil!
      req = IdentityClientCreateRequest.from_context(context, pre_read: @params.try(&.json))
      client, secret = identity.clients.create(req.name, user.organization_id, user.account_id, req.environment_uuid, req.scopes, user.account_id)
      Json(Views::ClientCreated).new(
        Views::ClientCreated.new(
          client_id: client.id,
          client_secret: secret,
          scopes: client.scopes,
          token_url: "#{identity.settings.issuer}/oauth/token",
        ),
        status: 201,
      )
    rescue ArgumentError | JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_client_request")
    end
  end

  struct IdentityClientRotateEndpoint
    include Azu::Endpoint(IdentityClientIdRequest, Json(Views::ClientRotated))
    include IdentityClientAdminAccess

    post "/v1/tenant/security/clients/:id/rotate"
    post "/auth/clients/:id/rotate"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Rotate an OAuth2 machine client secret"

    def initialize(@identity : Identity::Runtime?, @limits : RateLimiter?)
    end

    def call : Json(Views::ClientRotated)
      user = require_client_admin!(@limits.not_nil!)
      req = IdentityClientIdRequest.from_path(params.path["id"]? || /\A\/(?:v1\/tenant\/security|auth)\/clients\/([0-9a-fA-F-]{36})\/rotate\z/.match(context.request.path).try(&.[1]))
      id = req.client_uuid
      Json(Views::ClientRotated).new(Views::ClientRotated.new(client_id: id, client_secret: @identity.not_nil!.clients.rotate(id, user.organization_id, user.account_id)))
    end
  end

  struct IdentityClientRevokeEndpoint
    include Azu::Endpoint(IdentityClientIdRequest, Json(Views::EmptyObject))
    include IdentityClientAdminAccess

    delete "/v1/tenant/security/clients/:id"
    delete "/auth/clients/:id"
    require_role :admin
    require_scopes "console:write"
    audit! critical: true
    summary "Revoke an OAuth2 machine client"

    def initialize(@identity : Identity::Runtime?, @limits : RateLimiter?)
    end

    def call : Json(Views::EmptyObject)
      user = require_client_admin!(@limits.not_nil!)
      req = IdentityClientIdRequest.from_path(params.path["id"]? || /\A\/(?:v1\/tenant\/security|auth)\/clients\/([0-9a-fA-F-]{36})\z/.match(context.request.path).try(&.[1]))
      @identity.not_nil!.clients.revoke(req.client_uuid, user.organization_id, user.account_id)
      Json(Views::EmptyObject).empty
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
    configure_auth!(app)
    mount_oauth_endpoints(app)
    app.routes do
      endpoint IdentityCapabilitiesEndpoint.new(identity, mfa, federation, recovery)
      endpoint IdentityOidcStartEndpoint.new(federation)
      endpoint IdentityOidcCallbackEndpoint.new(federation)
      endpoint IdentityRecoveryEndpoint.new(recovery)
      endpoint IdentityMfaStatusEndpoint.new(mfa)
      endpoint IdentityMfaSetupEndpoint.new(mfa)
      endpoint IdentityMfaEnableEndpoint.new(mfa, login)
      endpoint IdentityMfaRecoveryCodesEndpoint.new(mfa)
      endpoint IdentityMfaDisableEndpoint.new(mfa)
      endpoint IdentityClientsListEndpoint.new(db, limits)
      endpoint IdentityClientCreateEndpoint.new(identity, limits)
      endpoint IdentityClientRotateEndpoint.new(identity, limits)
      endpoint IdentityClientRevokeEndpoint.new(identity, limits)
    end
  end

  class CustomerSignUpEndpoint
    include Azu::Endpoint(CustomerSignUpRequest, Json(Views::OrganizationList))

    post "/auth/signup"
    public!
    summary "Register customer account, create organization with admin role, and issue session"

    def initialize(@service : PasswordLogin?)
    end

    def call : Json(Views::OrganizationList)
      raise ApiFailure.new(403, "csrf_required") unless header["X-Requested-With"]? == "joobqui"
      service = @service
      # Closed unless JOOBQUI_SIGNUP_POLICY=open: answered before the body is read.
      raise ApiFailure.new(403, "sign_up_closed") unless service && service.signup_open?
      peer = context.request.remote_address.as?(Socket::IPAddress).try(&.address) || "unknown"
      req = CustomerSignUpRequest.from_context(context, pre_read: @params.try(&.json))
      cookie, response = service.signup(
        email: req.email,
        username: req.username,
        password: req.password,
        organization_name: req.organization_name,
        organization_slug: req.organization_slug,
        peer: peer,
      )
      cookies JoobQUI::SessionCookies.control_session(cookie)
      Json(Views::OrganizationList).new(response)
    end
  end

  class PasswordLoginEndpoint
    include Azu::Endpoint(PasswordLoginRequest, Json(Views::OrganizationList))

    post "/auth/login"
    public!
    summary "Authenticate with email and password"

    def initialize(@service : PasswordLogin?, @mfa : IdentityMfa? = nil); end

    def call : Json(Views::OrganizationList)
      raise ApiFailure.new(403, "csrf_required") unless header["X-Requested-With"]? == "joobqui"
      peer = context.request.remote_address.as?(Socket::IPAddress).try(&.address) || "unknown"
      login = @service.not_nil!
      cookie, response = if context.request.path == "/auth/login/mfa"
                           mfa_req = MfaLoginChallengeRequest.from_context(context, pre_read: @params.try(&.json))
                           service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
                           challenge = mfa_req.challenge == "browser" ? cookies[JoobQUI::SessionCookies::MFA_CHALLENGE_COOKIE]?.try(&.value).to_s : mfa_req.challenge
                           account, organization = service.complete(challenge, mfa_req.code, peer)
                           login.finish(account, organization, mfa_verified: true)
                         else
                           login_req = PasswordLoginRequest.from_context(context, pre_read: @params.try(&.json))
                           login.call(login_req.email, login_req.password, login_req.organization_id, peer)
                         end
      cookies JoobQUI::SessionCookies.control_session(cookie)
      Json(Views::OrganizationList).new(response)
    end
  end

  class PasswordLoginMfaEndpoint
    include Azu::Endpoint(MfaLoginChallengeRequest, Json(Views::OrganizationList))

    post "/auth/login/mfa"
    public!
    summary "Complete MFA step-up challenge for password login"

    def initialize(@service : PasswordLogin?, @mfa : IdentityMfa? = nil); end

    def call : Json(Views::OrganizationList)
      raise ApiFailure.new(403, "csrf_required") unless header["X-Requested-With"]? == "joobqui"
      peer = context.request.remote_address.as?(Socket::IPAddress).try(&.address) || "unknown"
      mfa_req = MfaLoginChallengeRequest.from_context(context, pre_read: @params.try(&.json))
      service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
      challenge = mfa_req.challenge == "browser" ? cookies[JoobQUI::SessionCookies::MFA_CHALLENGE_COOKIE]?.try(&.value).to_s : mfa_req.challenge
      account, organization = service.complete(challenge, mfa_req.code, peer)
      cookie, response = @service.not_nil!.finish(account, organization, mfa_verified: true)
      cookies JoobQUI::SessionCookies.control_session(cookie)
      Json(Views::OrganizationList).new(response)
    end
  end

  class LegacyCapabilitiesEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::Capabilities))

    get "/auth/capabilities"
    public!
    summary "Legacy authentication capabilities"

    def initialize(@mfa_enabled : Bool)
    end

    def call : Json(Views::Capabilities)
      Json(Views::Capabilities).new(
        Views::Capabilities.new(
          sign_up: "closed",
          sso: Views::CapabilitiesSso.new(enabled: false),
          recovery: false,
          mfa: @mfa_enabled,
          access_credential_login: true,
        )
      )
    end
  end
end
