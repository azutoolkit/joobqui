module JoobQUI::Api::Endpoints::SingleSignOn
  # A 302 with nothing in the body: the browser goes to `location`. Cookies set on the response before it is written go
  # with it.
  struct Redirect
    include Azu::Response

    def initialize(@location : String)
    end

    def render : String
      ""
    end

    def write_to(context : HTTP::Server::Context) : Nil
      context.response.status_code = 302
      context.response.headers["Location"] = @location
    end
  end

  # `GET /api/v1/auth/oidc/start`: to the identity provider.
  struct StartEndpoint
    include Azu::Endpoint(NoInput, Redirect)
    include Served

    get "/auth/oidc/start"
    public!
    summary "Begin single sign-on: redirects to the identity provider"
    description "Meant for a browser. Keeps a one-time state, nonce and PKCE verifier for ten minutes and ties them to this browser with a cookie."
    success_status 302

    def initialize(@sso : Resources::SingleSignOn)
    end

    def call : Redirect
      Redirect.new(@sso.start(api))
    end
  end

  # `GET /api/v1/auth/oidc/callback`: back from the provider, to the console (or to its sign-in page with `sso_error`).
  struct CallbackEndpoint
    include Azu::Endpoint(NoInput, Redirect)
    include Served

    get "/auth/oidc/callback"
    public!
    summary "Where the identity provider sends the browser back; signs the person in and redirects to the console"
    description "Meant for a browser. A refusal redirects to the sign-in page with `sso_error`."
    success_status 302

    def initialize(@sso : Resources::SingleSignOn)
    end

    def call : Redirect
      Redirect.new(@sso.callback(api))
    end
  end
end
