module JoobQUI::Api::Endpoints::SaasAuth
  def self.clear_cookie(context : HTTP::Server::Context, name : String, path : String) : Nil
    cookie = name == JoobQUI::SessionCookies::SAAS_ACCESS_COOKIE ? JoobQUI::SessionCookies.clear_saas_access : JoobQUI::SessionCookies.clear_saas_state
    context.response.cookies << cookie
  end

  struct StartEndpoint
    include Azu::Endpoint(NoInput, Redirect)

    def initialize(@login : Licensing::LoginState)
    end

    def call : Redirect
      url, state = @login.start
      cookies JoobQUI::SessionCookies.saas_state(state)
      Redirect.new(url, 303, no_store: true)
    end
  end

  struct CallbackEndpoint
    include Azu::Endpoint(NoInput, Redirect)

    def initialize(@login : Licensing::LoginState, @identity : Licensing::RemoteIdentity)
    end

    def call : Redirect
      query = params.query
      state = cookies[Licensing::LicensedGate::STATE_COOKIE]?.try(&.value)
      verifier = @login.finish(state, query["state"]?)
      SaasAuth.clear_cookie(context, Licensing::LicensedGate::STATE_COOKIE, "/api/v1/saas")
      raise Licensing::Failure.new(403, "login_denied") if query.has_key?("error")
      token = @identity.exchange(query["code"]?.to_s, verifier)
      raise Licensing::Failure.new(402, "paid_license_required") unless @identity.identity(token)
      cookies JoobQUI::SessionCookies.saas_access(token)
      Redirect.new("/ui/", 303, no_store: true)
    end
  end

  # What anyone may read about how this server signs people in. The entitlements (tier, seats, the live user count, the
  # expiry) are the operator's: they are on the Settings page and `license:status`, never in this public answer.
  struct LicenseStatusView
    include JSON::Serializable

    getter shared_login : Bool
    getter issuer : String
    getter configured : Bool
    # "Sign in with JoobQ" is offered: the server is connected with a verified licence.
    getter joobq_sign_in : Bool

    # Trial mode: the server runs on its organization's 14-day trial key. Public so the sign-in page and the console
    # can say how long the trial lasts, or that it ended and the console is locked. A trial has no entitlements to hide.
    @[JSON::Field(emit_null: true)]
    getter trial : TrialView?

    def initialize(@shared_login : Bool, @issuer : String, @configured : Bool, @joobq_sign_in : Bool = false, @trial : TrialView? = nil)
    end
  end

  # When the trial key ends (Unix ms) and whether it has.
  struct TrialView
    include JSON::Serializable

    getter expires_at : Int64
    getter ended : Bool

    def initialize(@expires_at : Int64, @ended : Bool)
    end
  end

  struct LicenseEndpoint
    include Azu::Endpoint(NoInput, Json(LicenseStatusView))

    def initialize(@settings : Licensing::Settings, @verifier : Licensing::DeploymentVerifier? = nil)
    end

    def call : Json(LicenseStatusView)
      header "Cache-Control", "no-store"
      if @verifier
        trial = @settings.trial.try { |claims| TrialView.new(claims.expires_at.to_unix_ms, claims.expired?) }
        Json.new(LicenseStatusView.new(shared_login: false, issuer: @settings.issuer, configured: true,
          joobq_sign_in: @settings.verified? && !@settings.trial?, trial: trial))
      else
        Json.new(LicenseStatusView.new(shared_login: true, issuer: @settings.issuer, configured: true))
      end
    end
  end

  struct SignOutEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)

    def initialize(@identity : Licensing::RemoteIdentity)
    end

    def call : Azu::Response::Empty
      raise Licensing::Failure.new(403, "csrf_required") unless header["X-Requested-With"]? == "joobqui"
      token = cookies[Licensing::LicensedGate::ACCESS_COOKIE]?.try(&.value)
      SaasAuth.clear_cookie(context, Licensing::LicensedGate::ACCESS_COOKIE, "/")
      begin
        @identity.revoke(token) if token
      rescue Licensing::Failure
        # Local sign-out always clears its browser cookie. The server token
        # still expires and can be revoked centrally; never preserve a cookie.
      end
      status 204
      Azu::Response::Empty.new
    end
  end
end
