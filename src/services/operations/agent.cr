require "./grant"
require "authly"
require "db"
require "../../api/auth"

class HTTP::Server::Context
  property operations_claims : JoobQUI::Operations::Claims?
end

module JoobQUI::Operations
  class Authenticator < JoobQUI::Api::Authenticator
    def authenticate(context : HTTP::Server::Context) : JoobQUI::Api::Principal?
      claims = context.operations_claims || return nil
      JoobQUI::Api::Principal.new(claims.subject, cookie: claims.browser,
        role: JoobQUI::Api::Role.from_wire?(claims.role).not_nil!)
    end
  end
end
