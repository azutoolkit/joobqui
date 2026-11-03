require "../../services/identity/runtime"
require "../../services/control_plane/auth"
require "../../services/control_plane/identity_federation"
require "../../services/control_plane/identity_recovery"
require "../../endpoints/control_plane/oauth_endpoints"
require "../../endpoints/control_plane/identity_endpoints"

module JoobQUI::ControlPlane
  # Explicit routing leaves paid-deployment OAuth to its versioned adapter.
  class IdentityHTTP
    include HTTP::Handler
    include IdentityMfaAccess
    include IdentityClientAdminAccess

    RECOVERY_PATHS   = %w[/auth/accounts /auth/password/forgot /auth/password/reset /auth/email/resend /auth/email/verify /reset /verify]
    WELL_KNOWN_PATHS = %w[/.well-known/openid-configuration /.well-known/oauth-authorization-server /.well-known/jwks.json]

    def initialize(
      @db : DB::Database,
      @identity : Identity::Runtime,
      @limits : RateLimiter,
      @legacy_metrics : String,
      @mfa : IdentityMfa? = nil,
      @login : PasswordLogin? = nil,
      @federation : IdentityFederation? = nil,
      @recovery : IdentityRecovery? = nil,
    )
    end

    def call(context : HTTP::Server::Context) : Nil
      request = context.request
      path = request.path
      if RECOVERY_PATHS.includes?(path)
        IdentityRecoveryEndpoint.new(@recovery).call(context)
        return
      elsif path == "/auth/oidc/start" || path == "/auth/oidc/callback"
        IdentityOidcEndpoint.new(@federation).call(context)
        return
      elsif path == "/auth/mfa" || path.starts_with?("/auth/mfa/")
        dispatch_mfa(context)
        return
      elsif path == "/auth/capabilities" && request.method == "GET"
        IdentityCapabilitiesEndpoint.new(@identity, @mfa, @federation, @recovery).call(context)
        return
      elsif path == "/oauth/authorize" && request.method == "GET"
        OAuthAuthorizeEndpoint.new(@db, @identity).call(context)
        return
      elsif path == "/oauth/userinfo" && request.method == "GET"
        OAuthUserinfoEndpoint.new(@db, @identity).call(context)
        return
      elsif path == "/metrics"
        authenticate_metrics(context)
      elsif path == "/oauth/token" && request.method == "POST"
        context.joobqui_oauth_pass = false
        OAuthTokenEndpoint.new(@identity, @limits).call(context)
        return unless context.joobqui_oauth_pass
      elsif path == "/oauth/introspect" && request.method == "POST"
        context.joobqui_oauth_pass = false
        OAuthIntrospectEndpoint.new(@identity, @limits).call(context)
        return unless context.joobqui_oauth_pass
      elsif path == "/oauth/revoke" && request.method == "POST"
        context.joobqui_oauth_pass = false
        OAuthRevokeEndpoint.new(@identity, @limits).call(context)
        return unless context.joobqui_oauth_pass
      elsif WELL_KNOWN_PATHS.includes?(path)
        if path.ends_with?("jwks.json")
          OAuthWellKnownJwksEndpoint.new.call(context)
        else
          OAuthWellKnownMetadataEndpoint.new(@identity).call(context)
        end
        return
      elsif path.starts_with?("/v1/tenant/security/clients")
        dispatch_clients(context)
        return
      end
      call_next(context)
    rescue ex : Authly::Error
      context.response.status_code = ex.code
      JsonResponse.new({error: ex.type.to_s}.to_json, status: ex.code).write_to(context)
    rescue Authly::StoreUnavailable | Authly::VerificationUnavailable
      raise ApiFailure.new(503, "identity_unavailable")
    ensure
      context.joobqui_metrics_authenticated = false
      context.joobqui_oauth_pass = false
    end

    private def authenticate_metrics(context : HTTP::Server::Context) : Nil
      value = context.request.headers["Authorization"]?.to_s
      token = value.starts_with?("Bearer ") ? value.byte_slice(7) : ""
      if token.includes?('.')
        pair = @identity.machine(token, "metrics") || raise ApiFailure.new(401, "unauthenticated")
        raise ApiFailure.new(403, "insufficient_scope") unless pair[1].organization_id.nil? && pair[0].scope?("metrics:read")
        context.joobqui_metrics_authenticated = true
      elsif Crypto::Subtle.constant_time_compare(token, @legacy_metrics) && !@legacy_metrics.empty?
        raise ApiFailure.new(401, "unauthenticated") unless @identity.legacy!
      else
        raise ApiFailure.new(401, "unauthenticated")
      end
    end

    private def dispatch_mfa(context : HTTP::Server::Context) : Nil
      case "#{context.request.method} #{context.request.path}"
      when "GET /auth/mfa"
        IdentityMfaStatusEndpoint.new(@mfa).call(context)
      when "POST /auth/mfa/setup"
        IdentityMfaSetupEndpoint.new(@mfa).call(context)
      when "POST /auth/mfa/enable"
        IdentityMfaEnableEndpoint.new(@mfa, @login).call(context)
      when "POST /auth/mfa/recovery-codes"
        IdentityMfaRecoveryCodesEndpoint.new(@mfa).call(context)
      when "POST /auth/mfa/disable"
        IdentityMfaDisableEndpoint.new(@mfa).call(context)
      else
        require_human_mfa_principal!(context)
        raise ApiFailure.new(503, "mfa_unavailable") unless @mfa
        JSON.parse(RequestBoundedBody.read(context, "application/json", 4096)) unless context.request.method == "GET"
        raise ApiFailure.new(404, "not_found")
      end
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_mfa_request")
    end

    private def dispatch_clients(context : HTTP::Server::Context) : Nil
      path, method = context.request.path, context.request.method
      root = "/v1/tenant/security/clients"
      if path == root && method == "GET"
        IdentityClientsListEndpoint.new(@db, @limits).call(context)
      elsif path == root && method == "POST"
        IdentityClientCreateEndpoint.new(@identity, @limits).call(context)
      elsif match = /\A\/v1\/tenant\/security\/clients\/([0-9a-fA-F-]{36})(\/rotate)?\z/.match(path)
        if method == "POST" && match[2]?
          IdentityClientRotateEndpoint.new(@identity, @limits).call(context)
        elsif method == "DELETE" && !match[2]?
          IdentityClientRevokeEndpoint.new(@identity, @limits).call(context)
        else
          require_client_admin!(context, @limits)
          raise ApiFailure.new(405, "method_not_allowed")
        end
      else
        require_client_admin!(context, @limits)
        raise ApiFailure.new(404, "not_found")
      end
    end
  end
end
