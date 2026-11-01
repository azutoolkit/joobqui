require "http"

module JoobQUI::Api::Pipeline
  # Finds who is calling. Without credentials only the public routes pass, and that is decided before routing, so a
  # stranger cannot probe which routes exist.
  class Authenticate
    include HTTP::Handler

    def initialize(@authenticator : Authenticator)
    end

    def call(context : HTTP::Server::Context) : Nil
      call = context.api_call
      principal = @authenticator.authenticate(context)
      call.principal = principal
      raise Unauthenticated.new unless principal || Handler.public?(context.request.method, call.path)

      call_next(context)
    end
  end
end
