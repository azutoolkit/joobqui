require "http"

module JoobQUI::Api::Pipeline
  # Hands the call to the API's Azu router: it matches (404/405 in the API's wording), checks the role, the second-factor
  # gate and the CSRF header, and runs the endpoint, which writes its own answer.
  class Process
    include HTTP::Handler

    def initialize(@router : Azu::Router)
    end

    def call(context : HTTP::Server::Context) : Nil
      @router.process(context)
      nil
    end
  end
end

module JoobQUI::Api::Pipeline
  # `GET /stream`, the live feed. It is routed like every call (so Azu's stage and hooks authenticate it, check the
  # viewer role and the second-factor gate), but it is a connection, not a request/response call: a browser session must
  # come from the console's own origin, and the handshake goes to the WebSocket upgrader. It is registered for a plain
  # GET (answered 426 in the envelope) and for the upgrade, and is not an entry of the API description.
  class StreamTarget
    include Azu::Routable

    def initialize(@stream : Stream::Upgrader?)
    end

    def call(context : HTTP::Server::Context)
      principal = context.api_call.principal || raise Unauthenticated.new
      guard_origin(context) if principal.cookie
      upgrader = @stream || raise NotFound.new("The live stream is not enabled")
      upgrader.call(context, principal)
    end

    # A browser always names the page opening a WebSocket in `Origin`, and SameSite does not keep another
    # origin on the same site (a sibling port or subdomain) from using the signed-in cookie. Only our own
    # origin may. (Scripts send no Origin, and use bearer tokens anyway.)
    private def guard_origin(context : HTTP::Server::Context) : Nil
      origin = context.request.headers["Origin"]? || return
      host = context.request.headers["Host"]?.try(&.downcase)
      same = host && URI.parse(origin).authority.try(&.downcase) == host
      raise Forbidden.new("The live stream is only available to the console's own origin.", "origin") unless same
    rescue URI::Error
      raise Forbidden.new("Malformed Origin header.", "origin")
    end
  end
end
