require "./admin_body"

module JoobQUI::Api::Endpoints::Session
  alias Answer = Json(Views::Session)

  # `GET /api/v1/session`: who the caller is and their role.
  struct ShowEndpoint
    include Azu::Endpoint(NoInput, Answer)
    include Served

    def call : Answer
      principal = api.principal
      Answer.new(Views::Session.new(principal.name, nil, principal.role.wire, principal.enrolling))
    end
  end

  # `{user, password}`, read as sign-in has always read them: a field that is not text is a missing one.
  struct SignInRequest
    include Contract
    AdminBody.fields user, password
  end

  # `POST /api/v1/session`
  struct SignInEndpoint
    include Azu::Endpoint(SignInRequest, Answer)
    include Served

    def initialize(@session : Resources::Session)
    end

    def call : Answer
      body = sign_in_request
      user = AdminBody.string(body.user, "user")
      password = AdminBody.string(body.password, "password")
      Answer.new(@session.sign_in(api, user, password))
    end
  end

  struct FinishMfaRequest
    include Contract
    AdminBody.fields challenge, code
  end

  # `POST /api/v1/session/mfa`
  struct FinishMfaEndpoint
    include Azu::Endpoint(FinishMfaRequest, Answer)
    include Served

    def initialize(@session : Resources::Session)
    end

    # A server without a second factor answers 404 before the body is read.
    def precheck(context : HTTP::Server::Context) : Nil
      @session.mfa
    end

    def call : Answer
      body = finish_mfa_request
      challenge = AdminBody.string(body.challenge, "challenge")
      code = AdminBody.string(body.code, "code")
      Answer.new(@session.finish_mfa(api, challenge, code))
    end
  end

  # `DELETE /api/v1/session`
  struct SignOutEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)
    include Served

    def initialize(@session : Resources::Session)
    end

    def call : Azu::Response::Empty
      @session.sign_out(api)
      status 204
      Azu::Response::Empty.new
    end
  end
end
