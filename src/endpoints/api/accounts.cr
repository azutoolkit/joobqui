require "../../requests/api/accounts_requests"

module JoobQUI::Api::Endpoints::Accounts
  # `POST /api/v1/accounts`
  struct CreateEndpoint
    include Azu::Endpoint(CreateRequest, Json(Views::Account))
    include Served

    post "/accounts"
    public!
    summary "Sign up for an account, where sign-up is open or by invite"
    success_status 201

    def initialize(@accounts : Resources::Accounts)
    end

    # A closed sign-up answers 403 before the body is read, whatever was sent.
    def precheck(context : HTTP::Server::Context) : Nil
      @accounts.refuse_if_closed
    end

    # The attempt is recorded (by the email, when the body names one) and counted before the other fields are insisted on.
    def call : Json(Views::Account)
      body = create_request
      @accounts.admit(api, text(body.email))
      email = AdminBody.string(body.email, "email")
      username = AdminBody.string(body.username, "username")
      password = AdminBody.string(body.password, "password")
      Json(Views::Account).new(@accounts.sign_up(email, username, password, text(body.invite)), 201)
    end

    private def text(value : JSON::Any?) : String?
      value.try(&.as_s?).presence
    end
  end
end
