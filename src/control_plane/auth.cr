require "./request_context"
require "./postgres"
require "../services/identity/runtime"
require "./identity_mfa"

module JoobQUI::ControlPlane
  class PostgresAuthenticator < Authenticator
    def initialize(@db : DB::Database, @identity : Identity::Runtime? = nil); end

    def authenticate(token : String, organization : String?) : Principal?
      if token.includes?('.')
        identity = @identity || return nil
        claims = identity.verify(token, "api") || return nil
        if claims["kind"]?.try(&.as_s?) == "machine"
          pair = identity.machine(token, "api") || return nil
          client = pair[1]
          org, owner = client.organization_id, client.account_id
          return nil unless org && owner && (!organization || organization == org.to_s)
          role = @db.query_one?("SELECT m.role FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 AND m.account_id=$2 AND a.active=true AND a.email_verified=true", org, owner, as: String) || return nil
          return Principal.new(org, owner, JoobQPro::Tenancy::Role.parse(role), client.environment_id, kind: "machine", credential_id: client.id.to_s, scopes: claims.scopes)
        end
        return nil unless claims["kind"]?.try(&.as_s?) == "human"
        principal = authenticate_hash(token, organization) || return nil
        return nil unless claims.subject == "account:#{principal.account_id}"
        mfa = @db.query_one("SELECT mfa_enabled FROM accounts WHERE id=$1", principal.account_id, as: Bool)
        verified = claims["mfa_verified"]?.try(&.as_bool?) == true
        return nil if mfa && !verified
        enrolling = !mfa && IdentityMfa.required?(@db, principal.account_id)
        return Principal.new(principal.organization_id, principal.account_id, principal.role, principal.environment_id, principal.organization_locked, mfa_enrolling: enrolling, mfa_verified: verified)
      end
      return nil unless /\A[0-9a-f]{64}\z/.matches?(token)
      principal = authenticate_hash(token, organization)
      if principal && @identity
        return nil if @db.query_one("SELECT mfa_enabled FROM accounts WHERE id=$1", principal.account_id, as: Bool)
        return nil unless @identity.not_nil!.legacy!
        if IdentityMfa.required?(@db, principal.account_id)
          principal = Principal.new(principal.organization_id, principal.account_id, principal.role, principal.environment_id, principal.organization_locked, mfa_enrolling: true)
        end
      end
      principal
    rescue ArgumentError
      nil
    end

    private def authenticate_hash(token : String, organization : String?) : Principal?
      hash = Digest::SHA256.hexdigest(token)
      row = @db.query_one?("SELECT t.organization_id,t.account_id,m.role,t.environment_id FROM control_tokens t JOIN organization_memberships m ON m.organization_id=t.organization_id AND m.account_id=t.account_id JOIN accounts a ON a.id=t.account_id WHERE t.token_hash=$1 AND t.revoked_at IS NULL AND (t.expires_at IS NULL OR t.expires_at>now()) AND a.active=true AND a.email_verified=true", hash, as: {UUID, Int64, String, UUID?})
      if row
        org, account, role, env = row
        return nil if organization && organization != org.to_s
        return Principal.new(org, account, JoobQPro::Tenancy::Role.parse(role), env)
      end
      browser = @db.query_one?("SELECT b.account_id,b.organization_id,b.environment_id FROM control_browser_sessions b JOIN accounts a ON a.id=b.account_id WHERE b.token_hash=$1 AND b.revoked_at IS NULL AND b.expires_at>now() AND a.active=true AND a.email_verified=true AND (EXISTS(SELECT 1 FROM control_tokens t WHERE t.token_hash=b.source_token_hash AND t.account_id=b.account_id AND t.revoked_at IS NULL AND (t.expires_at IS NULL OR t.expires_at>now())) OR EXISTS(SELECT 1 FROM control_sessions s WHERE s.token_hash=b.source_token_hash AND s.account_id=b.account_id AND s.revoked_at IS NULL AND s.expires_at>now()))", hash, as: {Int64, UUID?, UUID?})
      if browser
        account, locked_org, env = browser
        return nil if locked_org && organization && locked_org.to_s != organization
        selected = locked_org || (organization ? UUID.new(organization) : @db.query_one?("SELECT organization_id FROM organization_memberships WHERE account_id=$1 ORDER BY organization_id LIMIT 1", account, as: UUID))
        return nil unless selected
        role = @db.query_one?("SELECT role FROM organization_memberships WHERE organization_id=$1 AND account_id=$2", selected, account, as: String)
        return role ? Principal.new(selected, account, JoobQPro::Tenancy::Role.parse(role), env, organization_locked: !locked_org.nil?) : nil
      end
      return nil unless organization
      org = UUID.new(organization)
      row = @db.query_one?("SELECT s.account_id,m.role FROM control_sessions s JOIN accounts a ON a.id=s.account_id JOIN organization_memberships m ON m.account_id=s.account_id WHERE s.token_hash=$1 AND s.revoked_at IS NULL AND s.expires_at>now() AND a.active=true AND a.email_verified=true AND m.organization_id=$2", hash, org, as: {Int64, String})
      row ? Principal.new(org, row[0], JoobQPro::Tenancy::Role.parse(row[1]), organization_locked: false) : nil
    rescue ArgumentError
      nil
    end

    def issue(organization_id : UUID, account_id : Int64, environment_id : UUID? = nil) : String
      token = Random::Secure.hex(32)
      Records::ControlToken.insert(@db).values(token_hash: Digest::SHA256.hexdigest(token), organization_id: organization_id.to_s, account_id: account_id, environment_id: environment_id.try(&.to_s), expires_at: Records.database_time(@db) + 30.days).commit
      token
    end

    def revoke(token : String) : Nil
      @db.transaction do |tx|
        hash = Digest::SHA256.hexdigest(token)
        %w[control_tokens control_sessions control_browser_sessions].each do |table|
          tx.connection.exec("UPDATE #{table} SET revoked_at=now() WHERE token_hash=$1", hash)
        end
      end
    end
  end

  class IdentityPolicy
    def self.authorize(principal : Principal, method : String, path : String) : Nil
      if principal.mfa_enrolling
        allowed = {"GET /v1/console/session", "DELETE /v1/console/session", "GET /auth/mfa", "POST /auth/mfa/setup", "POST /auth/mfa/enable"}
        raise ApiFailure.new(403, "mfa_enrollment_required") unless allowed.includes?("#{method} #{path}")
      end
      if principal.kind == "machine"
        required = %w[GET HEAD OPTIONS].includes?(method) ? "console:read" : "console:write"
        raise ApiFailure.new(403, "insufficient_scope") unless principal.scopes.includes?(required)
        raise ApiFailure.new(403, "human_session_required") if path == "/v1/console/session" || path.starts_with?("/v1/licensing/authorization") || path.starts_with?("/auth/mfa")
      end
    end
  end

  class AuthHandler
    include HTTP::Handler

    def initialize(@authenticator : Authenticator); end

    def call(context : HTTP::Server::Context) : Nil
      return call_next(context) unless context.request.path.starts_with?("/v1/") || context.request.path == "/auth/mfa" || context.request.path.starts_with?("/auth/mfa/")
      value = context.request.headers["Authorization"]?.to_s
      cookie = context.request.cookies["joobqui.control_session"]?.try(&.value)
      if value.empty? && cookie
        raise ApiFailure.new(403, "csrf_required") if !{"GET", "HEAD", "OPTIONS"}.includes?(context.request.method) && context.request.headers["X-Requested-With"]? != "joobqui"
        token = cookie
      else
        raise ApiFailure.new(401, "unauthenticated") unless value.matches?(/\ABearer [A-Za-z0-9._-]{1,8192}\z/)
        token = value.byte_slice(7)
      end
      organization = context.request.headers["X-Organization-ID"]?
      # Downloads and browser WebSockets cannot attach custom headers. This is a
      # selector, not authority: the authenticator still verifies membership.
      if /\A\/v1\/environments\/[0-9a-fA-F-]{36}\/console\//.matches?(context.request.path)
        organization ||= context.request.query_params["organization_id"]?
      end
      principal = @authenticator.authenticate(token, organization)
      raise ApiFailure.new(401, "unauthenticated") unless principal
      IdentityPolicy.authorize(principal, context.request.method, context.request.path)
      context.joobqui_principal = principal
      call_next(context)
    ensure
      context.joobqui_principal = nil
    end
  end

  class EnvironmentHandler
    include HTTP::Handler
    ROUTE = /\A\/v1\/environments\/([0-9a-fA-F-]{36})\/(jobs|queues|dlq|workers|schedules|workflows|workflow-builds|workflow-archive|workflow-schedules)(?:\/[A-Za-z0-9_.:-]{1,200}\/(?:pause|resume|redrive))?\z/

    def initialize(@directory : JoobQPro::Tenancy::Directory, @provider : StoreProvider); end

    def call(context : HTTP::Server::Context) : Nil
      match = ROUTE.match(context.request.path)
      raise ApiFailure.new(404, "environment_not_found") if !match && context.request.path.starts_with?("/v1/environments/") && context.request.path.ends_with?("/jobs")
      return call_next(context) unless match
      principal = context.joobqui_principal || raise ApiFailure.new(401, "unauthenticated")
      id = UUID.new(match[1]) rescue raise ApiFailure.new(404, "environment_not_found")
      raise ApiFailure.new(404, "environment_not_found") if principal.environment_id && principal.environment_id != id
      raise ApiFailure.new(403, "forbidden_role") if context.request.method != "GET" && principal.role == JoobQPro::Tenancy::Role::Viewer
      environment = @directory.find(JoobQPro::Tenancy::Scope.new(principal.organization_id, id))
      raise ApiFailure.new(404, "environment_not_found") unless environment && environment.id == id && environment.organization_id == principal.organization_id && environment.status != "disabled"
      lease = @provider.acquire(environment)
      begin
        context.joobqui_tenant = TenantContext.new(principal, environment, lease.store)
        call_next(context)
      ensure
        context.joobqui_tenant = nil
        lease.close
      end
    end
  end
end
