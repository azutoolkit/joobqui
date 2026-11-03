require "azu"
require "authly"

module JoobQUI::Api
  # The API's authentication rules written as an Azu configuration: who is refused with which code, the role order, the
  # second-factor enrolment gate and the CSRF header. The API owns a private `Azu::Configuration` (not the global one) so
  # its router, hooks and error codes do not touch the control plane or the redirects.
  module AzuAuth
    class TokenAuthenticator < Azu::Auth::Authenticator
      alias Mapper = Proc(Azu::Auth::Identity, Authly::Claims, HTTP::Server::Context, Azu::Auth::Principal?)

      def initialize(
        @verifier : Authly::TokenVerifier,
        @scheme : Symbol = :jwt,
        @cookie_name : String? = nil,
        @mapper : Mapper? = nil,
      )
      end

      def authenticate(context : HTTP::Server::Context) : Azu::Auth::Principal?
        token = extract_token(context)
        return nil unless token

        claims = @verifier.verify(token)
        return nil unless claims
        identity = Azu::Auth::Identity.from_claims(claims.payload, auth_scheme: @scheme)
        context.authly_claims = claims
        if mapper = @mapper
          mapper.call(identity, claims, context)
        else
          identity
        end
      rescue ex : Authly::VerificationUnavailable
        raise Azu::Auth::VerificationUnavailable.new(ex.message || "Authentication verification service unavailable", ex)
      rescue Authly::Error | JWT::Error
        nil
      end

      private def extract_token(context : HTTP::Server::Context) : String?
        if cookie = @cookie_name
          return nil if context.request.headers.has_key?("Authorization")
          value = context.request.cookies[cookie]?.try(&.value)
          value if value && !value.blank?
        else
          extract_bearer_token(context)
        end
      end
    end

    def self.configure(config : Azu::Configuration) : Azu::Configuration
      # The API's defaults in one call: the error envelope, a 405 with `Allow`, no method override, and the body hygiene
      # (JSON content type, a JSON object). Errors are written by the configuration in force while the call runs, which is
      # this one.
      config.api_defaults!
      # Never the development error page: an unexpected error answers with a generic message, whatever the process runs as.
      config.env = Azu::Environment::Production
      auth = config.auth
      auth.enabled = true
      auth.role_hierarchy(Role.values.sort_by(&.value).map(&.wire))
      auth.unauthorized_code = "unauthenticated"
      auth.unauthorized_message = "Sign in required."
      auth.forbidden_code = "forbidden_role"
      auth.enrolment_error_code = "mfa_enrolment_required"
      auth.enrolment_error_message = "Set up two-factor authentication first: this account must have it before it can do anything else."

      csrf = config.csrf_guard
      csrf.enabled = true
      csrf.header_name = Handler::CSRF_HEADER
      csrf.expected_value = Handler::CSRF_VALUE
      csrf.error_code = "csrf"
      csrf.error_message = "Send the #{Handler::CSRF_HEADER}: #{Handler::CSRF_VALUE} header on state-changing requests."
      config
    end

    def self.configure_authly!(
      config : Azu::Configuration,
      verifier : Authly::TokenVerifier,
      *,
      cookie_name : String? = nil,
      provider : Bool = false,
      &mapper : Azu::Auth::Identity, Authly::Claims, HTTP::Server::Context -> Azu::Auth::Principal?
    ) : Azu::Auth::Authenticator
      configure(config)
      bearer = TokenAuthenticator.new(verifier, :jwt, nil, mapper)
      authenticator = if cookie = cookie_name
                        cookie_auth = TokenAuthenticator.new(verifier, :cookie, cookie, mapper)
                        Azu::Auth::ChainAuthenticator.new([bearer, cookie_auth] of Azu::Auth::Authenticator)
                      else
                        bearer
                      end
      config.auth.authenticator = authenticator
      config.auth.bearer_format = "JWT"
      config.auth.oauth_provider = provider
      config.auth.enabled = true
      authenticator
    end
  end
end

module JoobQUI
  alias AzuAuth = Api::AzuAuth
end
