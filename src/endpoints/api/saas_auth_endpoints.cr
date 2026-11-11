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

  struct LicenseStatusView
    include JSON::Serializable

    getter shared_login : Bool
    getter issuer : String
    getter configured : Bool
    getter eligible : Bool
    getter status : String
    getter tier : String
    getter max_users : Int32
    getter active_users : Int32
    getter sso_allowed : Bool
    getter paid_until : String?
    getter source : String
    # "Sign in with JoobQ" is offered: the server is connected with a verified licence.
    getter joobq_sign_in : Bool
    # What the plan in force unlocks beyond its limits (`Licensing::Feature`), and whether the licence has lapsed and
    # the server is at Community. `last_check_in_at` and `grace_until` let the console say when a lapse would begin.
    getter features : Array(String)
    getter lapsed : Bool
    getter last_check_in_at : String?
    getter grace_until : String?

    def initialize(
      @shared_login : Bool,
      @issuer : String,
      @configured : Bool,
      @eligible : Bool = true,
      @status : String = "active",
      @tier : String = "community",
      @max_users : Int32 = 3,
      @active_users : Int32 = 0,
      @sso_allowed : Bool = false,
      @paid_until : String? = nil,
      @source : String = "env",
      @joobq_sign_in : Bool = false,
      @features : Array(String) = [] of String,
      @lapsed : Bool = false,
      @last_check_in_at : String? = nil,
      @grace_until : String? = nil,
    )
    end
  end

  struct LicenseEndpoint
    include Azu::Endpoint(NoInput, Json(LicenseStatusView))

    def initialize(@settings : Licensing::Settings, @verifier : Licensing::DeploymentVerifier? = nil)
    end

    def call : Json(LicenseStatusView)
      header "Cache-Control", "no-store"
      if verifier = @verifier
        Json.new(
          LicenseStatusView.new(
            shared_login: false,
            issuer: @settings.issuer,
            configured: true,
            eligible: verifier.serves?,
            status: verifier.status,
            tier: verifier.tier,
            max_users: verifier.max_users,
            active_users: verifier.active_users_count,
            sso_allowed: verifier.sso_allowed?,
            paid_until: verifier.paid_until.try(&.to_rfc3339),
            source: verifier.source,
            joobq_sign_in: @settings.verified?,
            features: verifier.features,
            lapsed: verifier.lapsed_to_community?,
            last_check_in_at: verifier.last_check_in_at.try(&.to_rfc3339),
            grace_until: verifier.grace_until.try(&.to_rfc3339)
          )
        )
      else
        Json.new(
          LicenseStatusView.new(
            shared_login: true,
            issuer: @settings.issuer,
            configured: true
          )
        )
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
