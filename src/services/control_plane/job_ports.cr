module JoobQUI::ControlPlane
  class ApiFailure < Azu::Response::Error
    getter http_status : Int32

    def initialize(@http_status : Int32, @code : String, details : JSON::Any? = nil)
      status = HTTP::Status.from_value(@http_status)
      super(@code, status, [] of String, nil, code: @code, details: details, detail: @code)
      self.headers["Cache-Control"] = "no-store"
      self.headers["Retry-After"] = "60" if @http_status == 429
      self.headers["Retry-After"] = "1" if @http_status == 503 && @code == "identity_unavailable"
      self.headers["WWW-Authenticate"] = "Bearer" if @http_status == 401
    end

    def to_s(context : HTTP::Server::Context)
      context.response.status_code = @http_status
      context.response.content_type = "application/json"
      apply_headers(context)
      error = {"code" => JSON::Any.new(@code)}
      if det = details
        error["details"] = det
      end
      context.response << {error: error}.to_json
    end
  end

  class Principal < Azu::Auth::Identity
    getter organization_id : UUID
    getter account_id : Int64
    getter role : JoobQPro::Tenancy::Role
    getter environment_id : UUID?
    getter organization_locked : Bool
    getter kind : String
    getter credential_id : String?
    getter scopes : Array(String)
    getter mfa_enrolling : Bool
    getter mfa_verified : Bool
    getter authly_claims : Authly::Claims?

    def initialize(
      @organization_id : UUID,
      @account_id : Int64,
      @role : JoobQPro::Tenancy::Role,
      @environment_id : UUID? = nil,
      @organization_locked : Bool = true,
      @kind : String = "human",
      @credential_id : String? = nil,
      scopes : Array(String)? = nil,
      @mfa_enrolling : Bool = false,
      @mfa_verified : Bool = false,
      @authly_claims : Authly::Claims? = nil,
      auth_scheme : Symbol? = nil,
    )
      @scopes = if scopes && !scopes.empty?
                  scopes
                elsif @kind == "machine"
                  scopes || [] of String
                else
                  %w[console:read console:write]
                end
      scheme = auth_scheme || (@kind == "machine" ? :jwt : :cookie)
      super(
        id: @kind == "machine" ? "client:#{@credential_id}" : "account:#{@account_id}",
        roles: [@role.to_s.downcase],
        permissions: @scopes,
        auth_scheme: scheme,
        enrolment_pending: @mfa_enrolling,
        mfa_verified: @mfa_verified,
        claims: @authly_claims.try(&.payload) || {} of String => JSON::Any,
      )
    end

    def copy_with(
      organization_id = @organization_id,
      account_id = @account_id,
      role = @role,
      environment_id = @environment_id,
      organization_locked = @organization_locked,
      kind = @kind,
      credential_id = @credential_id,
      scopes = @scopes,
      mfa_enrolling = @mfa_enrolling,
      mfa_verified = @mfa_verified,
      authly_claims = @authly_claims,
      auth_scheme = @auth_scheme,
    ) : self
      self.class.new(
        organization_id: organization_id,
        account_id: account_id,
        role: role,
        environment_id: environment_id,
        organization_locked: organization_locked,
        kind: kind,
        credential_id: credential_id,
        scopes: scopes,
        mfa_enrolling: mfa_enrolling,
        mfa_verified: mfa_verified,
        authly_claims: authly_claims,
        auth_scheme: auth_scheme,
      )
    end

    def_equals_and_hash @organization_id, @account_id, @role, @environment_id, @organization_locked, @kind, @credential_id, @scopes, @mfa_enrolling, @mfa_verified

    def authorize!(method : String, path : String) : Nil
      if @mfa_enrolling
        allowed = {"GET /v1/console/session", "DELETE /v1/console/session", "GET /auth/mfa", "POST /auth/mfa/setup", "POST /auth/mfa/enable"}
        raise ApiFailure.new(403, "mfa_enrollment_required") unless allowed.includes?("#{method} #{path}")
      end
      if @kind == "machine"
        required = %w[GET HEAD OPTIONS].includes?(method) ? "console:read" : "console:write"
        raise ApiFailure.new(403, "insufficient_scope") unless @scopes.includes?(required)
        raise ApiFailure.new(403, "human_session_required") if path == "/v1/console/session" || path.starts_with?("/v1/licensing/authorization") || path.starts_with?("/auth/mfa")
      end
    end
  end

  abstract class Authenticator < Azu::Auth::Authenticator
    COOKIE = "joobqui.control_session"

    abstract def authenticate(token : String, organization : String?) : Principal?

    def authenticate(context : HTTP::Server::Context) : Azu::Auth::Principal?
      value = context.request.headers["Authorization"]?.to_s
      cookie = context.request.cookies[COOKIE]?.try(&.value)
      if value.empty? && cookie
        raise ApiFailure.new(403, "csrf_required") if !{"GET", "HEAD", "OPTIONS"}.includes?(context.request.method) && context.request.headers["X-Requested-With"]? != "joobqui"
        token = cookie
        scheme = :cookie
      else
        raise ApiFailure.new(401, "unauthenticated") unless value.matches?(/\ABearer [A-Za-z0-9._-]{1,8192}\z/)
        token = value.byte_slice(7)
        scheme = :jwt
      end
      organization = context.request.headers["X-Organization-ID"]?
      if /\A\/v1\/environments\/[0-9a-fA-F-]{36}\/console\//.matches?(context.request.path)
        organization ||= context.request.query_params["organization_id"]?
      end
      principal = authenticate(token, organization)
      raise ApiFailure.new(401, "unauthenticated") unless principal
      principal.authorize!(context.request.method, context.request.path)
      context.authly_claims = principal.authly_claims
      principal.copy_with(auth_scheme: scheme)
    end
  end

  abstract class RateLimiter
    abstract def allow?(bucket : String, limit : Int32, seconds : Int32 = 60) : Bool
  end

  record PublishedJob, queue : String, schema : JSON::Any, retries : Int32, ttl_ms : Int64

  abstract class OperationsPort
    abstract def read(resource : String, offset : Int32, queue : String, state : String, id : String) : JSON::Any
    abstract def redrive(claim : UUID, fingerprint : String, position : Int32, revision : String, jid : String) : Nil
    abstract def set_paused(resource : String, id : String, paused : Bool, actor : String) : Nil
  end

  abstract class EngineStore
    # Segregated optional capability; callers never receive database or Redis drivers.
    def operations : OperationsPort
      raise ApiFailure.new(503, "operations_unsupported")
    end

    def telemetry : JSON::Any
      raise ApiFailure.new(503, "telemetry_unavailable")
    end

    abstract def registry(job_type : String) : PublishedJob?
    abstract def receipt(id : UUID, fingerprint : String) : String?
    abstract def admit(id : UUID, fingerprint : String, queue : String, wire : String) : String
  end

  abstract class StoreLease
    abstract def store : EngineStore
    abstract def close : Nil
  end

  abstract class StoreProvider
    abstract def acquire(environment : JoobQPro::Tenancy::Environment) : StoreLease
  end

  record TenantContext, principal : Principal, environment : JoobQPro::Tenancy::Environment, store : EngineStore
end
