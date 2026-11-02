require "../services/identity/runtime"
require "./auth"
require "./identity_federation"
require "./identity_recovery"

module JoobQUI::ControlPlane
  # Explicit routing leaves paid-deployment OAuth to its versioned adapter.
  class IdentityHTTP
    include HTTP::Handler

    def initialize(@db : DB::Database, @identity : Identity::Runtime, @limits : RateLimiter, @legacy_metrics : String, @mfa : IdentityMfa? = nil, @login : PasswordLogin? = nil, @federation : IdentityFederation? = nil, @recovery : IdentityRecovery? = nil); end

    RECOVERY_PATHS   = %w[/auth/accounts /auth/password/forgot /auth/password/reset /auth/email/resend /auth/email/verify /reset /verify]
    WELL_KNOWN_PATHS = %w[/.well-known/openid-configuration /.well-known/oauth-authorization-server /.well-known/jwks.json]

    def call(context : HTTP::Server::Context) : Nil
      request = context.request
      path = request.path
      if RECOVERY_PATHS.includes?(path)
        return (@recovery || raise ApiFailure.new(503, "recovery_unavailable")).call(context)
      elsif path == "/auth/oidc/start" || path == "/auth/oidc/callback"
        return (@federation || raise ApiFailure.new(503, "sso_unavailable")).call(context)
      elsif path == "/auth/mfa" || path.starts_with?("/auth/mfa/")
        return mfa(context)
      elsif path == "/auth/capabilities" && request.method == "GET"
        return capabilities(context)
      elsif path == "/oauth/authorize" && request.method == "GET"
        return authorize(context)
      elsif path == "/oauth/userinfo" && request.method == "GET"
        return userinfo(context)
      elsif path == "/metrics"
        authenticate_metrics(context)
      elsif path == "/oauth/token" && request.method == "POST"
        return if oauth_token(context)
      elsif %w[/oauth/introspect /oauth/revoke].includes?(path) && request.method == "POST"
        return if introspect_or_revoke(context, path)
      elsif WELL_KNOWN_PATHS.includes?(path)
        return well_known(context, path)
      elsif path.starts_with?("/v1/tenant/security/clients")
        return clients(context)
      end
      call_next(context)
    rescue ex : Authly::Error
      context.response.status_code = ex.code
      respond(context, {error: ex.type.to_s}.to_json)
    rescue Authly::StoreUnavailable | Authly::VerificationUnavailable
      raise ApiFailure.new(503, "identity_unavailable")
    ensure
      context.joobqui_metrics_authenticated = false
    end

    private def capabilities(context : HTTP::Server::Context) : Nil
      respond(context, {
        sign_up:                 @recovery.try(&.signup) ? "open" : "closed",
        sso:                     {enabled: @federation.try(&.enabled?) || false, name: "Single sign-on", only: false},
        recovery:                @recovery.try(&.enabled?) || false,
        mfa:                     !@mfa.nil?,
        access_credential_login: @identity.settings.mode == "dual",
      }.to_json)
    end

    private def authorize(context : HTTP::Server::Context) : Nil
      params = context.request.query_params
      raise ApiFailure.new(400, "unsupported_response_type") unless params["response_type"]? == "code"
      id, redirect = params["client_id"]?.to_s, params["redirect_uri"]?.to_s
      raise Authly::Error.invalid_redirect_uri unless @identity.clients.valid_redirect?(id, redirect)
      raise Authly::Error.invalid_scope unless @identity.clients.allowed_scopes?(id, params["scope"]?.to_s)
      raise Authly::Error.invalid_request unless params["code_challenge_method"]? == "S256" && /\A[A-Za-z0-9_-]{43}\z/.matches?(params["code_challenge"]?.to_s) && /\A[A-Za-z0-9_-]{32,128}\z/.matches?(params["state"]?.to_s)
      org_id = @db.query_one("SELECT organization_id FROM licensed_deployments WHERE id=$1", UUID.new(id), as: UUID).to_s
      context.response.status_code = 303
      context.response.headers["Location"] = "/ui/authorize?" + URI::Params{"client_id" => id, "redirect_uri" => redirect, "challenge" => params["code_challenge"], "state" => params["state"], "scope" => params["scope"].to_s, "nonce" => params["nonce"]?.to_s, "organization_id" => org_id}.to_s
    end

    private def userinfo(context : HTTP::Server::Context) : Nil
      header = context.request.headers["Authorization"]?.to_s
      raise ApiFailure.new(401, "unauthenticated") unless header.starts_with?("Bearer ")
      token = header.lchop("Bearer ")
      raise ApiFailure.new(401, "unauthenticated") if token.bytesize > 4096
      decoded = begin
        Authly.jwt_decode(token)[0]
      rescue
        raise ApiFailure.new(401, "unauthenticated")
      end
      id = decoded["cid"]?.try(&.as_s?) || raise ApiFailure.new(401, "unauthenticated")
      claims = @identity.verify(token, "deployments/#{id}") || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "insufficient_scope") unless claims.scope?("openid")
      row = @db.query_one?("SELECT organization_id,origin FROM licensed_deployments WHERE id=$1 AND disabled_at IS NULL", UUID.new(id), as: {UUID, String}) || raise ApiFailure.new(401, "unauthenticated")
      target = JoobQUI::Licensing::Deployment.new(UUID.new(id), row[0], row[1])
      ledger = JoobQUI::Licensing::Ledger.new(@db, identity: @identity)
      person = ledger.identity(target, token) || raise ApiFailure.new(401, "unauthenticated")
      info = {"sub" => JSON::Any.new("account:#{person.subject}")}
      info["name"] = JSON::Any.new(person.name) if claims.scope?("profile")
      if claims.scope?("email")
        email, verified = @db.query_one("SELECT email,email_verified FROM accounts WHERE id=$1", person.subject.to_i64, as: {String, Bool})
        info["email"] = JSON::Any.new(email)
        info["email_verified"] = JSON::Any.new(verified)
      end
      respond(context, info.to_json)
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

    # Returns true if the request was fully handled (client_credentials), false if it should pass to the next handler (authorization_code).
    private def oauth_token(context : HTTP::Server::Context) : Bool
      text = read_bounded_body(context, "application/x-www-form-urlencoded", 8192)
      params = URI::Params.parse(text)
      context.request.body = text
      raise ApiFailure.new(400, "unsupported_grant_type") unless %w[client_credentials authorization_code].includes?(params["grant_type"]?.to_s)
      return false unless params["grant_type"]? == "client_credentials"

      peer = context.request.remote_address.as?(Socket::IPAddress).try(&.address) || "unknown"
      raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("oauth:#{Digest::SHA256.hexdigest(peer)}", 60)
      id, secret = Authly::ClientAuthentication.credentials(context)
      respond(context, @identity.machine_token(id.to_s, secret.to_s, params["scope"]?.to_s))
      true
    end

    private def introspect_or_revoke(context : HTTP::Server::Context, path : String) : Bool
      text = read_bounded_body(context, "application/x-www-form-urlencoded", 8192)
      params = URI::Params.parse(text)
      context.request.body = text
      id, secret = Authly::ClientAuthentication.credentials(context)
      context.request.body = text
      client = @identity.clients.find(id.to_s) || return false

      raise ApiFailure.new(401, "invalid_client") unless @identity.clients.authorized?(id.to_s, secret.to_s)
      raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("client:#{client.id}", 120)
      pair = @identity.machine(params["token"]?.to_s, client.organization_id ? "api" : "metrics")
      claims = pair && pair[1].id == client.id ? pair[0] : nil
      if path == "/oauth/revoke"
        @identity.store.revoke(claims.id.not_nil!) if claims
        respond(context, "{}")
      else
        respond(context, claims ? {active: true, client_id: client.id, sub: claims.subject, scope: claims.scopes.join(' '), exp: claims["exp"].as_i64, token_type: "Bearer"}.to_json : {active: false}.to_json)
      end
      true
    end

    private def well_known(context : HTTP::Server::Context, path : String) : Nil
      raise ApiFailure.new(405, "method_not_allowed") unless %w[GET HEAD].includes?(context.request.method)
      if path.ends_with?("jwks.json")
        Authly::JWKSHandler.handle(context)
      else
        # Advertise only the host's enabled routes, scopes and response modes.
        issuer = @identity.settings.issuer
        respond(context, {
          issuer:                                issuer,
          authorization_endpoint:                "#{issuer}/oauth/authorize",
          token_endpoint:                        "#{issuer}/oauth/token",
          jwks_uri:                              "#{issuer}/.well-known/jwks.json",
          revocation_endpoint:                   "#{issuer}/oauth/revoke",
          introspection_endpoint:                "#{issuer}/oauth/introspect",
          grant_types_supported:                 %w[authorization_code client_credentials],
          response_types_supported:              ["code"],
          response_modes_supported:              ["query"],
          userinfo_endpoint:                     "#{issuer}/oauth/userinfo",
          subject_types_supported:               ["public"],
          scopes_supported:                      %w[openid profile email selfhost:operate console:read console:write metrics:read],
          token_endpoint_auth_methods_supported: %w[client_secret_basic client_secret_post],
          code_challenge_methods_supported:      ["S256"],
          id_token_signing_alg_values_supported: ["RS256"],
        }.to_json)
      end
    end

    private def mfa(context) : Nil
      principal = context.joobqui_principal || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "human_session_required") unless principal.kind == "human" && context.request.headers["Authorization"]?.to_s.empty?
      service = @mfa || raise ApiFailure.new(503, "mfa_unavailable")
      body = context.request.method == "GET" ? JSON.parse("{}") : JSON.parse(read_bounded_body(context, "application/json", 4096))
      account = principal.account_id
      result = case "#{context.request.method} #{context.request.path}"
               when "GET /auth/mfa"        then service.status(account)
               when "POST /auth/mfa/setup" then service.setup(account)
               when "POST /auth/mfa/enable"
                 codes = service.enable(account, body["code"].as_s)
                 cookie, _ = @login.not_nil!.finish(account, principal.organization_id.to_s, mfa_verified: true)
                 context.response.cookies << HTTP::Cookie.new("joobqui.control_session", cookie, path: "/", secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, max_age: 1.hour)
                 codes
               when "POST /auth/mfa/recovery-codes" then service.regenerate(account, body["code"].as_s)
               when "POST /auth/mfa/disable"
                 service.disable(account, body["password"].as_s, body["code"].as_s)
                 "{}"
               else
                 raise ApiFailure.new(404, "not_found")
               end
      respond(context, result)
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_mfa_request")
    end

    private def clients(context) : Nil
      principal = context.joobqui_principal || raise ApiFailure.new(401, "unauthenticated")
      raise ApiFailure.new(403, "human_session_required") unless principal.kind == "human"
      raise ApiFailure.new(403, "admin_required") unless principal.role == JoobQPro::Tenancy::Role::Admin && principal.environment_id.nil?
      raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("clients:#{principal.organization_id}", 30)
      path, method = context.request.path, context.request.method
      root = "/v1/tenant/security/clients"
      result = if path == root && method == "GET"
                 rows = @db.query_all("SELECT id,name,account_id,environment_id,scopes,revision,revoked_at FROM authly_clients WHERE organization_id=$1 ORDER BY created_at DESC LIMIT 100", principal.organization_id) do |r|
                   {id: r.read(UUID), name: r.read(String), account_id: r.read(Int64?), environment_id: r.read(UUID?), scopes: r.read(String), revision: r.read(Int64), revoked_at: r.read(Time?)}
                 end
                 {clients: rows}.to_json
               elsif path == root && method == "POST"
                 body = JSON.parse(context.request.body.try(&.gets_to_end) || "{}")
                 raise ApiFailure.new(422, "invalid_client_request") unless (body.as_h.keys - %w[name scopes environment_id]).empty?
                 env = body["environment_id"]?.try(&.as_s?).try { |s| UUID.new(s) }
                 client, secret = @identity.clients.create(body["name"].as_s, principal.organization_id, principal.account_id, env, body["scopes"].as_s, principal.account_id)
                 context.response.status_code = 201
                 {client_id: client.id, client_secret: secret, scopes: client.scopes, token_url: "#{@identity.settings.issuer}/oauth/token"}.to_json
               elsif match = /\A\/v1\/tenant\/security\/clients\/([0-9a-fA-F-]{36})(\/rotate)?\z/.match(path)
                 id = UUID.new(match[1])
                 if method == "POST" && match[2]?
                   {client_id: id, client_secret: @identity.clients.rotate(id, principal.organization_id, principal.account_id)}.to_json
                 elsif method == "DELETE" && !match[2]?
                   @identity.clients.revoke(id, principal.organization_id, principal.account_id)
                   "{}"
                 else
                   raise ApiFailure.new(405, "method_not_allowed")
                 end
               else
                 raise ApiFailure.new(404, "not_found")
               end
      respond(context, result)
    rescue ArgumentError | JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_client_request")
    end

    private def read_bounded_body(context : HTTP::Server::Context, expected_content_type : String, max_bytes : Int32) : String
      raise ApiFailure.new(415, "unsupported_media_type") unless context.request.headers["Content-Type"]?.to_s.split(';').first == expected_content_type
      io = IO::Memory.new
      context.request.body.try { |body| IO.copy(body, io, max_bytes + 1) }
      raise ApiFailure.new(413, "request_too_large") if io.size > max_bytes
      io.to_s
    end

    private def respond(context, text : String) : Nil
      context.response.content_type = "application/json"
      context.response.headers["Cache-Control"] = "no-store"
      context.response << text
    end
  end
end
