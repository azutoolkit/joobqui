require "azu"
require "authly"
require "../../responses/control_plane/json_response"
require "../../requests/control_plane/oauth_requests"
require "../../services/identity/runtime"
require "../../services/licensing/ledger"

class HTTP::Server::Context
  property joobqui_oauth_pass : Bool = false
end

module JoobQUI::ControlPlane
  module OAuthErrorBridge
    private def with_oauth_errors(& : -> JsonResponse) : JsonResponse
      yield
    rescue ex : Authly::Error
      JsonResponse.new({error: ex.type.to_s}.to_json, status: ex.code)
    rescue Authly::StoreUnavailable | Authly::VerificationUnavailable
      raise ApiFailure.new(503, "identity_unavailable")
    end
  end

  struct OAuthAuthorizeEndpoint
    include Azu::Endpoint(OAuthAuthorizeRequest, JsonResponse)
    include OAuthErrorBridge

    def initialize(@db : DB::Database, @identity : Identity::Runtime)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      with_oauth_errors do
        req = OAuthAuthorizeRequest.from_query(context.request.query_params)
        raise ApiFailure.new(400, "unsupported_response_type") unless req.response_type == "code"
        id, redirect = req.client_id, req.redirect_uri
        raise Authly::Error.invalid_redirect_uri unless @identity.clients.valid_redirect?(id, redirect)
        raise Authly::Error.invalid_scope unless @identity.clients.allowed_scopes?(id, req.scope)
        raise Authly::Error.invalid_request unless req.code_challenge_method == "S256" && /\A[A-Za-z0-9_-]{43}\z/.matches?(req.code_challenge) && /\A[A-Za-z0-9_-]{32,128}\z/.matches?(req.state)
        org_id = @db.query_one("SELECT organization_id FROM licensed_deployments WHERE id=$1", UUID.new(id), as: UUID).to_s
        location = "/ui/authorize?" + URI::Params{
          "client_id"       => id,
          "redirect_uri"    => redirect,
          "challenge"       => req.code_challenge,
          "state"           => req.state,
          "scope"           => req.scope,
          "nonce"           => req.nonce,
          "organization_id" => org_id,
        }.to_s
        JsonResponse.new("", status: 303, content_type: "", headers: {"Location" => location})
      end
    end
  end

  struct OAuthUserinfoEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)
    include OAuthErrorBridge

    def initialize(@db : DB::Database, @identity : Identity::Runtime)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      with_oauth_errors do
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
        JsonResponse.new(info.to_json)
      end
    end
  end

  struct OAuthTokenEndpoint
    include Azu::Endpoint(OAuthTokenRequest, JsonResponse)
    include OAuthErrorBridge

    def initialize(@identity : Identity::Runtime, @limits : RateLimiter, @fallback : Azu::Routable? = nil)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      with_oauth_errors do
        req = OAuthTokenRequest.from_context(context)
        raise ApiFailure.new(400, "unsupported_grant_type") unless %w[client_credentials authorization_code].includes?(req.grant_type)
        unless req.grant_type == "client_credentials"
          context.request.body = req.raw_body
          if fallback = @fallback
            fallback.call(context)
            halt!(context.response.status_code)
          end
          context.joobqui_oauth_pass = true
          halt!(context.response.status_code)
        end

        peer = context.request.remote_address.as?(Socket::IPAddress).try(&.address) || "unknown"
        raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("oauth:#{Digest::SHA256.hexdigest(peer)}", 60)
        id, secret = Authly::ClientAuthentication.credentials(context)
        JsonResponse.new(@identity.machine_token(id.to_s, secret.to_s, req.scope))
      end
    end
  end

  struct OAuthIntrospectEndpoint
    include Azu::Endpoint(OAuthTokenIntrospectRequest, JsonResponse)
    include OAuthErrorBridge

    def initialize(@identity : Identity::Runtime, @limits : RateLimiter, @fallback : Azu::Routable? = nil)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      with_oauth_errors do
        req = OAuthTokenIntrospectRequest.from_context(context)
        id, secret = Authly::ClientAuthentication.credentials(context)
        context.request.body = req.raw_body
        client = @identity.clients.find(id.to_s)
        unless client
          if fallback = @fallback
            fallback.call(context)
            halt!(context.response.status_code)
          end
          context.joobqui_oauth_pass = true
          halt!(context.response.status_code)
        end

        raise ApiFailure.new(401, "invalid_client") unless @identity.clients.authorized?(id.to_s, secret.to_s)
        raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("client:#{client.id}", 120)
        pair = @identity.machine(req.token, client.organization_id ? "api" : "metrics")
        claims = pair && pair[1].id == client.id ? pair[0] : nil
        body = claims ? {active: true, client_id: client.id, sub: claims.subject, scope: claims.scopes.join(' '), exp: claims["exp"].as_i64, token_type: "Bearer"}.to_json : {active: false}.to_json
        JsonResponse.new(body)
      end
    end
  end

  struct OAuthRevokeEndpoint
    include Azu::Endpoint(OAuthTokenIntrospectRequest, JsonResponse)
    include OAuthErrorBridge

    def initialize(@identity : Identity::Runtime, @limits : RateLimiter, @fallback : Azu::Routable? = nil)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      with_oauth_errors do
        req = OAuthTokenIntrospectRequest.from_context(context)
        id, secret = Authly::ClientAuthentication.credentials(context)
        context.request.body = req.raw_body
        client = @identity.clients.find(id.to_s)
        unless client
          if fallback = @fallback
            fallback.call(context)
            halt!(context.response.status_code)
          end
          context.joobqui_oauth_pass = true
          halt!(context.response.status_code)
        end

        raise ApiFailure.new(401, "invalid_client") unless @identity.clients.authorized?(id.to_s, secret.to_s)
        raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("client:#{client.id}", 120)
        pair = @identity.machine(req.token, client.organization_id ? "api" : "metrics")
        claims = pair && pair[1].id == client.id ? pair[0] : nil
        @identity.store.revoke(claims.id.not_nil!) if claims
        JsonResponse.new("{}")
      end
    end
  end

  struct OAuthWellKnownMetadataEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    def initialize(@identity : Identity::Runtime)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      raise ApiFailure.new(405, "method_not_allowed") unless %w[GET HEAD].includes?(context.request.method)
      issuer = @identity.settings.issuer
      JsonResponse.new({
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

  struct OAuthWellKnownJwksEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      raise ApiFailure.new(405, "method_not_allowed") unless %w[GET HEAD].includes?(context.request.method)
      Authly::JWKSHandler.handle(context)
      halt!(context.response.status_code)
    end
  end
end
