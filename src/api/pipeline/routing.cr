require "http"

module JoobQUI::Api::Pipeline
  # What Azu's router holds for an API route: its pattern (metrics label by it) and the action to run.
  class RouteTarget
    include Azu::Routable

    getter pattern : String
    getter role : Role

    def initialize(@pattern : String, @role : Role, @action : Action, @dispatch : Dispatch)
    end

    def call(context : HTTP::Server::Context)
      @dispatch.run(context, @action)
    end
  end

  # A path the API lists as public but has no route for (single sign-on routes while it is off) is a 404, as for any
  # unknown path, not a 401 from the authentication stage that never learns the route is not there.
  class PublicRoutes
    include HTTP::Handler

    def initialize(@router : Router)
    end

    def call(context : HTTP::Server::Context) : Nil
      path = context.api_call.path
      @router.route(context.request.method, path) if Handler.public?(context.request.method, path)
      call_next(context)
    end
  end

  # Who is calling, for the audit row and the action. Azu's authentication stage skips the public routes, but the API
  # still wants to know a caller who sent valid credentials there (the audit row names them, and a bearer token is
  # exempt from the CSRF header), so the authenticator is asked again for those.
  class Identify
    include HTTP::Handler

    def initialize(@authenticator : Authenticator)
    end

    def call(context : HTTP::Server::Context) : Nil
      principal = context.principal? || @authenticator.authenticate(context)
      context.principal = principal if principal
      context.api_call.principal = principal.as?(Principal)
      call_next(context)
    end
  end

  # Hands the call to the API's Azu router. A verb the API has no routes for (OPTIONS, PATCH, ...) is answered by the
  # in-house router's 404/405 so the wording and the `Allow` header are the API's own.
  class Process
    include HTTP::Handler

    def initialize(@router : Router, @azu : Azu::Router)
    end

    def call(context : HTTP::Server::Context) : Nil
      if Router::VERBS.has_key?(context.request.method)
        @azu.process(context)
      else
        @router.route(context.request.method, context.api_call.path)
      end
      nil
    end
  end
end
