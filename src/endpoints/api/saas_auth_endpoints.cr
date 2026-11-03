require "../../services/licensing/client"

module JoobQUI::Api::Endpoints::SaasAuth
  def self.clear_cookie(context : HTTP::Server::Context, name : String, path : String) : Nil
    context.response.cookies << HTTP::Cookie.new(name, "", path: path, secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Lax, max_age: 0.seconds)
  end

  struct SeeOther
    include Azu::Response

    def initialize(@location : String)
    end

    def render : String
      ""
    end

    def write_to(context : HTTP::Server::Context) : Nil
      context.response.status_code = 303
      context.response.headers["Cache-Control"] = "no-store"
      context.response.headers["Location"] = @location
    end
  end

  struct StartEndpoint
    include Azu::Endpoint(NoInput, SeeOther)

    def initialize(@login : Licensing::LoginState)
    end

    def call : SeeOther
      url, state = @login.start
      context.response.cookies << HTTP::Cookie.new(Licensing::LicensedGate::STATE_COOKIE, state, secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Lax, path: "/api/v1/saas", max_age: 5.minutes)
      SeeOther.new(url)
    end
  end

  struct CallbackEndpoint
    include Azu::Endpoint(NoInput, SeeOther)

    def initialize(@login : Licensing::LoginState, @identity : Licensing::RemoteIdentity)
    end

    def call : SeeOther
      params = context.request.query_params
      state = context.request.cookies[Licensing::LicensedGate::STATE_COOKIE]?.try(&.value)
      verifier = @login.finish(state, params["state"]?)
      SaasAuth.clear_cookie(context, Licensing::LicensedGate::STATE_COOKIE, "/api/v1/saas")
      raise Licensing::Failure.new(403, "login_denied") if params.has_key?("error")
      token = @identity.exchange(params["code"]?.to_s, verifier)
      raise Licensing::Failure.new(402, "paid_license_required") unless @identity.identity(token)
      context.response.cookies << HTTP::Cookie.new(Licensing::LicensedGate::ACCESS_COOKIE, token, secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, path: "/", max_age: 1.hour)
      SeeOther.new("/ui/")
    end
  end

  struct LicenseEndpoint
    include Azu::Endpoint(NoInput, Json(NamedTuple(shared_login: Bool, issuer: String, configured: Bool)))

    def initialize(@settings : Licensing::Settings)
    end

    def call : Json(NamedTuple(shared_login: Bool, issuer: String, configured: Bool))
      context.response.headers["Cache-Control"] = "no-store"
      Json.new({shared_login: true, issuer: @settings.issuer, configured: true})
    end
  end

  struct SignOutEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Empty)

    def initialize(@identity : Licensing::RemoteIdentity)
    end

    def call : Azu::Response::Empty
      raise Licensing::Failure.new(403, "csrf_required") unless context.request.headers["X-Requested-With"]? == "joobqui"
      token = context.request.cookies[Licensing::LicensedGate::ACCESS_COOKIE]?.try(&.value)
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
