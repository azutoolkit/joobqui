module JoobQUI::ControlPlane
  class AuthHandler
    include HTTP::Handler
    include Azu::Auth::AuthenticationStage

    def initialize(@authenticator : Authenticator)
    end

    def call(context : HTTP::Server::Context) : Nil
      return call_next(context) if Azu.current_config.router.public_route?(context)
      path = context.request.path
      return call_next(context) unless path.starts_with?("/v1/") || path == "/auth/mfa" || path.starts_with?("/auth/mfa/") || path == "/auth/clients" || path.starts_with?("/auth/clients/")
      context.principal = @authenticator.authenticate(context)
      call_next(context)
    ensure
      context.principal = nil
      context.authly_claims = nil
    end
  end
end
