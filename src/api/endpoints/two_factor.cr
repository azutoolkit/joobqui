require "../../requests/api/admin_body"

module JoobQUI::Api::Endpoints::TwoFactor
  # The account behind the session, or the 403 of a token: checked before the body is read.
  def self.account(two_factor : Resources::TwoFactor, context : HTTP::Server::Context) : Int64
    two_factor.account(context.joobqui_api_request.not_nil!.principal)
  end

  # `GET /api/v1/mfa`
  struct StatusEndpoint
    include Azu::Endpoint(NoInput, Json(Mfa::Status))
    include Served

    get "/mfa"
    enrolment_exempt!
    summary "Whether two-factor authentication is on for this account"

    def initialize(@two_factor : Resources::TwoFactor)
    end

    def call : Json(Mfa::Status)
      Json(Mfa::Status).new(@two_factor.status(api.principal))
    end
  end

  # `POST /api/v1/mfa/setup`
  struct SetupEndpoint
    include Azu::Endpoint(NoInput, Json(Mfa::Setup))
    include Served

    post "/mfa/setup"
    require_role :viewer
    enrolment_exempt!
    summary "Start enrolling: a secret and an otpauth address for an authenticator app, shown once"

    def initialize(@two_factor : Resources::TwoFactor)
    end

    def call : Json(Mfa::Setup)
      Json(Mfa::Setup).new(@two_factor.setup(api))
    end
  end

  struct CodeRequest
    include Contract
    AdminBody.fields code
  end

  # `POST /api/v1/mfa/enable`: answers the recovery codes, once.
  struct EnableEndpoint
    include Azu::Endpoint(CodeRequest, Json(Resources::RecoveryCodes))
    include Served

    post "/mfa/enable"
    require_role :viewer
    enrolment_exempt!
    summary "Turn two-factor authentication on with a code from the app; answers the recovery codes, shown once"

    def initialize(@two_factor : Resources::TwoFactor)
    end

    def precheck(context : HTTP::Server::Context) : Nil
      TwoFactor.account(@two_factor, context)
    end

    def call : Json(Resources::RecoveryCodes)
      Json(Resources::RecoveryCodes).new(@two_factor.enable(api, AdminBody.string(code_request.code, "code")))
    end
  end

  # `POST /api/v1/mfa/recovery-codes`: replaces them.
  struct RecoveryCodesEndpoint
    include Azu::Endpoint(CodeRequest, Json(Resources::RecoveryCodes))
    include Served

    post "/mfa/recovery-codes"
    require_role :viewer
    summary "Replace the recovery codes (needs a valid code); answers the new ones, shown once"

    def initialize(@two_factor : Resources::TwoFactor)
    end

    def precheck(context : HTTP::Server::Context) : Nil
      TwoFactor.account(@two_factor, context)
    end

    def call : Json(Resources::RecoveryCodes)
      Json(Resources::RecoveryCodes).new(@two_factor.regenerate_recovery_codes(api, AdminBody.string(code_request.code, "code")))
    end
  end

  struct DisableRequest
    include Contract
    AdminBody.fields code, password
  end

  # `POST /api/v1/mfa/disable`
  struct DisableEndpoint
    include Azu::Endpoint(DisableRequest, Azu::Response::Empty)
    include Served

    post "/mfa/disable"
    require_role :viewer
    summary "Turn two-factor authentication off (needs the password and a code or recovery code)"
    success_status 204

    def initialize(@two_factor : Resources::TwoFactor)
    end

    def precheck(context : HTTP::Server::Context) : Nil
      TwoFactor.account(@two_factor, context)
    end

    def call : Azu::Response::Empty
      body = disable_request
      @two_factor.disable(api, AdminBody.string(body.code, "code"), AdminBody.string(body.password, "password"))
      status 204
      Azu::Response::Empty.new
    end
  end

  # `POST /api/v1/users/:id/mfa/reset`: an admin removes another account's second factor.
  struct ResetEndpoint
    include Azu::Endpoint(NoInput, Json(Resources::MfaReset))
    include Served

    post "/users/:id/mfa/reset"
    require_role :admin
    summary "Reset another account's two-factor authentication and end its sessions"

    def initialize(@two_factor : Resources::TwoFactor)
    end

    def call : Json(Resources::MfaReset)
      Json(Resources::MfaReset).new(@two_factor.reset(api, params["id"]))
    end
  end
end
