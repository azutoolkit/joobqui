require "../../services/licensing/client"
require "../../requests/no_input"
require "../../responses/json"

module JoobQUI::Licensing::Endpoints
  STATE_COOKIE  = "joobqui.saas_state"
  ACCESS_COOKIE = "joobqui.saas"
  STATE_PATH    = "/api/v1/saas"

  def self.clear(context : HTTP::Server::Context, name : String, path : String) : Nil
    context.response.cookies << HTTP::Cookie.new(name, "", path: path, secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Lax, max_age: 0.seconds)
  end

  # The answer of the sign-in routes that end in a browser redirect: never cached, always `303`.
  module SeeOther
    private def see_other(url : String) : Azu::Response::Empty
      status 303
      header "Cache-Control", "no-store"
      header "Location", url
      Azu::Response::Empty.new
    end
  end

  # `GET /api/v1/saas/start`: sends the browser to the shared sign-in page.
  struct StartEndpoint
    include Azu::Endpoint(Api::NoInput, Azu::Response::Empty)
    include SeeOther

    get "/api/v1/saas/start"

    def initialize(@login : LoginState)
    end

    def call : Azu::Response::Empty
      url, state = @login.start
      context.response.cookies << HTTP::Cookie.new(STATE_COOKIE, state, secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Lax, path: STATE_PATH, max_age: 5.minutes)
      see_other(url)
    end
  end

  # `GET /api/v1/saas/callback`: trades the code for a token and keeps it in a cookie. A refusal is raised as
  # `Failure`; the gate turns it into a redirect to the console's sign-in page.
  struct CallbackEndpoint
    include Azu::Endpoint(Api::NoInput, Azu::Response::Empty)
    include SeeOther

    get "/api/v1/saas/callback"

    def initialize(@login : LoginState, @identity : RemoteIdentity)
    end

    def call : Azu::Response::Empty
      query = context.request.query_params
      state = context.request.cookies[STATE_COOKIE]?.try(&.value)
      verifier = @login.finish(state, query["state"]?)
      Endpoints.clear(context, STATE_COOKIE, STATE_PATH)
      raise Failure.new(403, "login_denied") if query.has_key?("error")
      token = @identity.exchange(query["code"]?.to_s, verifier)
      raise Failure.new(402, "paid_license_required") unless @identity.identity(token)
      context.response.cookies << HTTP::Cookie.new(ACCESS_COOKIE, token, secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, path: "/", max_age: 1.hour)
      see_other("/ui/")
    end
  end

  # `/api/v1/license`: says that sign-in is shared, and with whom. Any ordinary verb answers it, as it always has.
  struct LicenseEndpoint
    alias Body = NamedTuple(shared_login: Bool, issuer: String, configured: Bool)

    include Azu::Endpoint(Api::NoInput, Api::Json(Body))

    get "/api/v1/license"
    post "/api/v1/license"
    put "/api/v1/license"
    patch "/api/v1/license"
    delete "/api/v1/license"

    def initialize(@settings : Settings)
    end

    def call : Api::Json(Body)
      header "Cache-Control", "no-store"
      Api::Json(Body).new({shared_login: true, issuer: @settings.issuer, configured: true})
    end
  end

  # `DELETE /api/v1/session`: signs out of the shared login. The browser cookie is always cleared; the token is revoked
  # centrally if that can be done now, and expires on its own if not.
  struct SignOutEndpoint
    include Azu::Endpoint(Api::NoInput, Azu::Response::Empty)

    delete "/api/v1/session"

    def initialize(@identity : RemoteIdentity)
    end

    def call : Azu::Response::Empty
      raise Failure.new(403, "csrf_required") unless context.request.headers["X-Requested-With"]? == "joobqui"
      token = context.request.cookies[ACCESS_COOKIE]?.try(&.value)
      Endpoints.clear(context, ACCESS_COOKIE, "/")
      begin
        @identity.revoke(token) if token
      rescue Failure
        # Local sign-out always clears its browser cookie. The server token still expires and can be revoked
        # centrally; never preserve a cookie.
      end
      status 204
      Azu::Response::Empty.new
    end
  end

  # The gate's own small Azu app: these routes sit in front of the API's router (and its authentication), so they are
  # registered on a router of their own, not in the API's OpenAPI document.
  def self.router(settings : Settings, identity : RemoteIdentity, login : LoginState) : {Azu::Router, HTTP::Handler}
    config = Azu::Configuration.new
    config.router.head_wrapping = false
    config.router.method_override = false
    router = config.router
    router.endpoint(StartEndpoint.new(login))
    router.endpoint(CallbackEndpoint.new(login, identity))
    router.endpoint(LicenseEndpoint.new(settings))
    router.endpoint(SignOutEndpoint.new(identity))
    {router, Azu::App.new(config).dispatcher}
  end
end
