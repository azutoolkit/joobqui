module JoobQUI::Identity
  # Rate limits of the OAuth back channel (`/oauth/token`, `/oauth/introspect`): per client id and caller address, and
  # per address alone. Behind a proxy that does not pass the caller's address (`JOOBQUI_CLIENT_IP_HEADER`) every caller
  # shares one address, so the client id keeps one deployment's calls from spending another's.
  module OAuthLimits
    # Set by the portal (`ControlPlane.register_licensing`): whether a call of this flow may go ahead. Unset (specs,
    # self-hosted builds that link these endpoints) everything goes ahead.
    class_property check : Proc(HTTP::Server::Context, String, Bool)? = nil

    # {per client and address, per address} a minute. Introspection runs for every console request of a self-hosted
    # server (cached 5 seconds per token), so its limits are high: they stop floods, not busy deployments.
    LIMITS = {"token" => {300, 1200}, "introspect" => {6000, 20000}}

    def self.allow?(context : HTTP::Server::Context, flow : String) : Bool
      @@check.try(&.call(context, flow)) != false
    end

    # The client id the call names (Basic credentials, else the form's `client_id`), bounded; "-" when none.
    def self.client_id(context : HTTP::Server::Context) : String
      header = context.request.headers["Authorization"]?.to_s
      if header.starts_with?("Basic ")
        decoded = Base64.decode_string(header.lchop("Basic ").strip) rescue ""
        return decoded.split(':', 2).first.byte_slice(0, 200)
      end
      (context.request.form_params["client_id"]? || "-").byte_slice(0, 200)
    rescue
      "-"
    end
  end

  struct OAuthTokenEndpoint
    include Azu::Endpoint(Azu::Request, JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthTokenResponse))

    post "/oauth/token"
    public!
    csrf_exempt!
    content_types "application/x-www-form-urlencoded", "application/json"
    summary "OAuth 2.0 token issuance and exchange endpoint"

    def initialize(@flow : String)
    end

    def call : JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthTokenResponse)
      unless OAuthLimits.allow?(context, "token")
        return JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthTokenResponse).new({error: "rate_limited"}.to_json, status: 429, headers: {"Retry-After" => "60"})
      end
      params = context.request.form_params
      grant_type = params.fetch("grant_type", "")
      raise Authly::Error.unsupported_grant_type unless Authly.config.grant_types.includes?(grant_type)
      client_id = Authly::ClientAuthentication.authenticate(context)
      halt!(context.response.status_code) unless client_id
      _, client_secret = Authly::ClientAuthentication.credentials(context)
      redirect_uri = params.fetch("redirect_uri", "")
      code = params.fetch("code", "")
      code_verifier = params.fetch("code_verifier", "")
      scope = params["scope"]?

      if grant_type == "authorization_code" && (runtime = Runtime.current) && runtime.clients.deployment(client_id)
        body = runtime.exchange_deployment_code(client_id, client_secret.to_s, code, code_verifier, redirect_uri)
        return JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthTokenResponse).new(body)
      end

      access_token = Authly.access_token(
        grant_type: grant_type,
        client_id: client_id,
        client_secret: client_secret.to_s,
        username: params.fetch("username", ""),
        password: params.fetch("password", ""),
        redirect_uri: redirect_uri,
        code: code,
        verifier: code_verifier,
        refresh_token: params.fetch("refresh_token", ""),
        scope: scope,
        cert_thumbprint: extract_certificate_thumbprint(context),
        options: Authly.config.issuance_options.try(&.call(client_id, grant_type)),
      )
      if runtime = Runtime.current
        runtime.store.store(access_token.jti, Authly.jwt_decode(access_token.access_token)[0].as_h)
      end
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthTokenResponse).new(access_token.to_json)
    rescue e : Azu::Response::Error
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthTokenResponse).new({error: e.code}.to_json, status: e.status_code)
    rescue e : Authly::Error
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthTokenResponse).new({error: e.type.to_s}.to_json, status: e.code)
    rescue Authly::StoreUnavailable | Authly::VerificationUnavailable
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthTokenResponse).new({error: {code: "identity_unavailable", message: "Identity service unavailable"}}.to_json, status: 503)
    end

    private def extract_certificate_thumbprint(context : HTTP::Server::Context) : String?
      return unless Authly.config.require_certificate_bound_tokens?
      certificate = Authly::CertificateValidator.extract_certificate(context)
      return unless certificate
      return unless Authly::CertificateValidator.valid_certificate?(certificate, Authly.config.trusted_ca_certificates)
      Authly::CertificateValidator.calculate_thumbprint(certificate)
    end
  end

  struct OAuthAuthorizeEndpoint
    include Azu::Endpoint(Azu::Request, JoobQUI::ControlPlane::JsonResponse)

    get "/oauth/authorize"
    post "/oauth/authorize"
    public!
    content_types "application/x-www-form-urlencoded", "application/json"
    summary "OAuth 2.0 / OIDC authorization endpoint"
    success_status 303

    def initialize(@flow : String)
    end

    def call : JoobQUI::ControlPlane::JsonResponse
      if runtime = Runtime.current
        params = context.request.query_params
        unless params["response_type"]?.to_s == "code"
          return JoobQUI::ControlPlane::JsonResponse.new({error: {code: "unsupported_response_type", message: "Unsupported response_type"}}.to_json, status: 400)
        end
        id = params["client_id"]?.to_s
        redirect = params["redirect_uri"]?.to_s
        scope = params["scope"]? || "selfhost:operate openid profile email"
        code_challenge_method = params["code_challenge_method"]? || "S256"
        code_challenge = params["code_challenge"]?.to_s
        state = params["state"]?.to_s
        nonce = params["nonce"]?.to_s
        raise Authly::Error.invalid_redirect_uri unless runtime.clients.valid_redirect?(id, redirect)
        raise Authly::Error.invalid_scope unless runtime.clients.allowed_scopes?(id, scope)
        raise Authly::Error.invalid_request unless code_challenge_method == "S256" && /\A[A-Za-z0-9_-]{43}\z/.matches?(code_challenge) && /\A[A-Za-z0-9_-]{32,128}\z/.matches?(state)
        dep = runtime.clients.deployment(id) || raise Authly::Error.unauthorized_client
        location = "/ui/authorize?" + URI::Params{
          "client_id"       => id,
          "redirect_uri"    => redirect,
          "challenge"       => code_challenge,
          "state"           => state,
          "scope"           => scope,
          "nonce"           => nonce,
          "organization_id" => dep[2].to_s,
        }.to_s
        return JoobQUI::ControlPlane::JsonResponse.redirect(location, status: 303)
      end
      JoobQUI::ControlPlane::JsonResponse.new({error: {code: "identity_unavailable", message: "Identity service unavailable"}}.to_json, status: 503)
    rescue e : Authly::Error
      JoobQUI::ControlPlane::JsonResponse.new({error: e.type.to_s}.to_json, status: e.code)
    rescue Authly::StoreUnavailable | Authly::VerificationUnavailable
      JoobQUI::ControlPlane::JsonResponse.new({error: {code: "identity_unavailable", message: "Identity service unavailable"}}.to_json, status: 503)
    end
  end

  struct OAuthUserInfoEndpoint
    include Azu::Endpoint(Azu::Request, JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OidcUserInfoResponse))

    get "/oauth/userinfo"
    public!
    csrf_exempt!
    summary "OIDC UserInfo endpoint"

    def initialize(@flow : String)
    end

    def call : JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OidcUserInfoResponse)
      if runtime = Runtime.current
        status_code, body = runtime.userinfo_response(context.request.headers["Authorization"]?.to_s)
        return JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OidcUserInfoResponse).new(body, status: status_code)
      end
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OidcUserInfoResponse).new({error: "invalid_token"}.to_json, status: 401)
    rescue Authly::StoreUnavailable | Authly::VerificationUnavailable
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OidcUserInfoResponse).new({error: {code: "identity_unavailable", message: "Identity service unavailable"}}.to_json, status: 503)
    end
  end

  struct OAuthIntrospectEndpoint
    include Azu::Endpoint(Azu::Request, JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthIntrospectResponse))

    post "/oauth/introspect"
    post "/introspect"
    public!
    csrf_exempt!
    content_types "application/x-www-form-urlencoded", "application/json"
    summary "OAuth 2.0 token introspection endpoint (RFC 7662)"

    def initialize(@flow : String)
    end

    def call : JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthIntrospectResponse)
      unless OAuthLimits.allow?(context, "introspect")
        return JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthIntrospectResponse).new({error: "rate_limited"}.to_json, status: 429, headers: {"Retry-After" => "60"})
      end
      client_id = Authly::ClientAuthentication.authenticate(context)
      halt!(context.response.status_code) unless client_id
      token = context.request.form_params["token"]? || ""
      if runtime = Runtime.current
        JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthIntrospectResponse).new(runtime.introspect_token(client_id, token))
      else
        JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthIntrospectResponse).new(Authly.introspect(token).to_json)
      end
    rescue e : Azu::Response::Error
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthIntrospectResponse).new({error: e.code}.to_json, status: e.status_code)
    rescue e : Authly::Error
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthIntrospectResponse).new({error: e.type.to_s}.to_json, status: e.code)
    rescue Authly::StoreUnavailable | Authly::VerificationUnavailable
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthIntrospectResponse).new({error: {code: "identity_unavailable", message: "Identity service unavailable"}}.to_json, status: 503)
    end
  end

  struct OAuthRevokeEndpoint
    include Azu::Endpoint(Azu::Request, JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthRevokeResponse))

    post "/oauth/revoke"
    post "/revoke"
    public!
    csrf_exempt!
    content_types "application/x-www-form-urlencoded", "application/json"
    summary "OAuth 2.0 token revocation endpoint (RFC 7009)"

    def initialize(@flow : String)
    end

    def call : JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthRevokeResponse)
      unless context.request.method == "POST"
        return JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthRevokeResponse).new("Method not allowed", status: 405, content_type: "text/plain")
      end
      client_id = Authly::ClientAuthentication.authenticate(context)
      halt!(context.response.status_code) unless client_id
      token = context.request.form_params["token"]? || ""
      if runtime = Runtime.current
        runtime.revoke_token(client_id, token)
        JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthRevokeResponse).new(JoobQUI::ControlPlane::Views::OAuthRevokeResponse.new(true))
      else
        Authly.revoke(token) if Authly::TokenManager.instance.issued_to?(token, client_id)
        JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthRevokeResponse).new("Token revoked successfully", content_type: "text/plain")
      end
    rescue e : Azu::Response::Error
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthRevokeResponse).new({error: e.code}.to_json, status: e.status_code)
    rescue e : Authly::Error
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthRevokeResponse).new({error: e.type.to_s}.to_json, status: e.code)
    rescue Authly::StoreUnavailable | Authly::VerificationUnavailable
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OAuthRevokeResponse).new({error: {code: "identity_unavailable", message: "Identity service unavailable"}}.to_json, status: 503)
    end
  end

  struct OidcDiscoveryEndpoint
    include Azu::Endpoint(Azu::Request, JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OidcDiscoveryMetadata))

    get "/.well-known/openid-configuration"
    get "/.well-known/oauth-authorization-server"
    public!
    csrf_exempt!
    summary "OpenID Connect and OAuth 2.0 discovery metadata"

    def initialize(@flow : String)
    end

    def call : JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OidcDiscoveryMetadata)
      base_url = Authly.config.base_url
      pkce_methods = Authly.config.enforce_pkce_s256? ? ["S256"] : ["S256", "plain"]
      metadata = Hash(String, JSON::Any).new
      metadata["issuer"] = JSON::Any.new(Authly.config.issuer)
      metadata["authorization_endpoint"] = JSON::Any.new("#{base_url}/oauth/authorize")
      metadata["token_endpoint"] = JSON::Any.new("#{base_url}/oauth/token")
      metadata["userinfo_endpoint"] = JSON::Any.new("#{base_url}/oauth/userinfo")
      metadata["jwks_uri"] = JSON::Any.new("#{base_url}/.well-known/jwks.json")
      metadata["registration_endpoint"] = JSON::Any.new("#{base_url}/oauth/register") if Authly.config.allow_dynamic_registration?
      metadata["revocation_endpoint"] = JSON::Any.new("#{base_url}/oauth/revoke")
      metadata["introspection_endpoint"] = JSON::Any.new("#{base_url}/oauth/introspect")
      metadata["pushed_authorization_request_endpoint"] = JSON::Any.new("#{base_url}/oauth/par")
      metadata["scopes_supported"] = JSON.parse(%w[openid profile email console:read console:write metrics:read selfhost:operate].to_json)
      metadata["response_types_supported"] = JSON.parse((Authly.config.grant_types.includes?("implicit") ? ["code", "token"] : ["code"]).to_json)
      metadata["grant_types_supported"] = JSON.parse(Authly.config.grant_types.to_json)
      metadata["subject_types_supported"] = JSON.parse(["public"].to_json)
      metadata["id_token_signing_alg_values_supported"] = JSON.parse(["RS256"].to_json)
      metadata["token_endpoint_auth_methods_supported"] = JSON.parse(["client_secret_basic", "client_secret_post"].to_json)
      metadata["code_challenge_methods_supported"] = JSON.parse(pkce_methods.to_json)
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OidcDiscoveryMetadata).new(metadata.to_json)
    rescue e : Exception
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::OidcDiscoveryMetadata).new({error: "server_error", error_description: e.message}.to_json, status: 500)
    end
  end

  struct OidcJwksEndpoint
    include Azu::Endpoint(Azu::Request, JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::JwksDocument))

    get "/.well-known/jwks.json"
    public!
    csrf_exempt!
    summary "JSON Web Key Set (JWKS)"

    def initialize(@flow : String)
    end

    def call : JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::JwksDocument)
      body = Authly::JWKS.new.to_json
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::JwksDocument).new(
        body,
        content_type: "application/jwk-set+json",
        headers: {"Cache-Control" => "public, max-age=300"}
      )
    rescue ArgumentError
      JoobQUI::ControlPlane::Json(JoobQUI::ControlPlane::Views::JwksDocument).new(
        {error: "server_error", error_description: "The signing key cannot be published"}.to_json,
        status: 500,
        headers: {"Cache-Control" => "no-store"}
      )
    end
  end
end

module JoobQUI::ControlPlane
  def self.mount_oauth_endpoints(app : Azu::App) : Nil
    return if app.router.registered_routes.any? { |route| route.path == "/oauth/token" }

    app.routes do
      endpoint JoobQUI::Identity::OAuthTokenEndpoint.new("token")
      endpoint JoobQUI::Identity::OAuthAuthorizeEndpoint.new("authorize")
      endpoint JoobQUI::Identity::OAuthUserInfoEndpoint.new("userinfo")
      endpoint JoobQUI::Identity::OAuthIntrospectEndpoint.new("introspect")
      endpoint JoobQUI::Identity::OAuthRevokeEndpoint.new("revoke")
      endpoint JoobQUI::Identity::OidcDiscoveryEndpoint.new("discovery")
      endpoint JoobQUI::Identity::OidcJwksEndpoint.new("jwks")
    end

    handler = Authly::Handler.new
    target = Azu::Router::Target.wrap(Azu::Router::HandlerAdapter.new(handler, handler.class.name, ""))
    oauth_content_types = ["application/x-www-form-urlencoded", "application/json"]
    browser_opts = Azu::RouteOptions.new(public: true, content_types: oauth_content_types)
    api_opts = Azu::RouteOptions.new(public: true, csrf_exempt: true, content_types: oauth_content_types)

    app.router.get "/device", target, browser_opts
    app.router.post "/device", target, browser_opts
    app.router.get "/oauth/social/:provider", target, browser_opts
    app.router.get "/oauth/social/:provider/callback", target, api_opts
    app.router.post "/oauth/social/:provider/callback", target, api_opts
    ["/oauth/challenge", "/oauth/par", "/oauth/device/code", "/oauth/register"].each do |route_path|
      app.router.post route_path, target, api_opts
    end
  end
end

module Authly
  class AccessTokenHandler
    def self.handle(context)
      JoobQUI::Identity::OAuthTokenEndpoint.new("token").call(context)
    end
  end

  class RefreshTokenHandler
    def self.handle(context : HTTP::Server::Context)
      JoobQUI::Identity::OAuthTokenEndpoint.new("refresh").call(context)
    end
  end

  class AuthorizationHandler
    def self.handle(context)
      JoobQUI::Identity::OAuthAuthorizeEndpoint.new("authorize").call(context)
    end
  end

  class UserInfoHandler
    def self.handle(context)
      JoobQUI::Identity::OAuthUserInfoEndpoint.new("userinfo").call(context)
    end
  end

  class IntrospectHandler
    def self.handle(context)
      JoobQUI::Identity::OAuthIntrospectEndpoint.new("introspect").call(context)
    end
  end

  class RevokeHandler
    def self.handle(context)
      JoobQUI::Identity::OAuthRevokeEndpoint.new("revoke").call(context)
    end
  end

  class DiscoveryHandler
    def self.handle(context)
      JoobQUI::Identity::OidcDiscoveryEndpoint.new("discovery").call(context)
    end
  end

  class JWKSHandler
    def self.handle(context)
      JoobQUI::Identity::OidcJwksEndpoint.new("jwks").call(context)
    end
  end
end
