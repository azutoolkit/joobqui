require "../../requests/api/admin_body"

module JoobQUI::Api::Endpoints::Recovery
  # The same words for every address (see `Resources::Recovery`).
  alias Notice = Json(NamedTuple(message: String))

  struct EmailRequest
    include Contract
    AdminBody.fields email
  end

  # `POST /api/v1/password/forgot`: answers 202 for any address, and sends the mail (or not) without saying which.
  struct ForgotEndpoint
    include Azu::Endpoint(EmailRequest, Notice)
    include Served

    post "/password/forgot"
    public!
    summary "Ask for a password reset link by email"

    def initialize(@recovery : Resources::Recovery)
    end

    # The attempt is recorded, by the address when the body names one, and counted against the client before the address
    # is insisted on.
    def call : Notice
      email = email_request.email
      @recovery.admit_email(api, "password.forgot", email.try(&.as_s?).presence)
      @recovery.forgot(AdminBody.string(email, "email").strip.downcase)
      Notice.new({message: Resources::Recovery::ACCEPTED}, 202)
    end
  end

  # `POST /api/v1/email/resend`: the same, for the confirmation mail.
  struct ResendEndpoint
    include Azu::Endpoint(EmailRequest, Notice)
    include Served

    post "/email/resend"
    public!
    summary "Send the verification email again"

    def initialize(@recovery : Resources::Recovery)
    end

    def call : Notice
      email = email_request.email
      @recovery.admit_email(api, "email.resend", email.try(&.as_s?).presence)
      @recovery.resend(AdminBody.string(email, "email").strip.downcase)
      Notice.new({message: Resources::Recovery::RESENT}, 202)
    end
  end

  struct ResetRequest
    include Contract
    AdminBody.fields token, password
  end

  # `POST /api/v1/password/reset`
  struct ResetEndpoint
    include Azu::Endpoint(ResetRequest, Azu::Response::Empty)
    include Served

    post "/password/reset"
    public!
    summary "Set a new password with a reset token"

    def initialize(@recovery : Resources::Recovery)
    end

    # Recorded and counted before the body is read.
    def precheck(context : HTTP::Server::Context) : Nil
      @recovery.admit(context.joobqui_api_request.not_nil!, "password.reset")
    end

    def call : Azu::Response::Empty
      body = reset_request
      @recovery.reset(api, AdminBody.string(body.token, "token"), AdminBody.string(body.password, "password"))
      status 204
      Azu::Response::Empty.new
    end
  end

  struct VerifyRequest
    include Contract
    AdminBody.fields token
  end

  # `POST /api/v1/email/verify`
  struct VerifyEndpoint
    include Azu::Endpoint(VerifyRequest, Azu::Response::Empty)
    include Served

    post "/email/verify"
    public!
    summary "Confirm an email address with its token"

    def initialize(@recovery : Resources::Recovery)
    end

    # Recorded and counted before the body is read.
    def precheck(context : HTTP::Server::Context) : Nil
      @recovery.admit(context.joobqui_api_request.not_nil!, "email.verify")
    end

    def call : Azu::Response::Empty
      @recovery.verify(AdminBody.string(verify_request.token, "token"))
      status 204
      Azu::Response::Empty.new
    end
  end
end
