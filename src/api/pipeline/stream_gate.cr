require "http"

module JoobQUI::Api::Pipeline
  # `GET /stream` is the live feed, not a request/response call: same authentication, then the connection goes to the
  # WebSocket handler. Everything else passes on.
  class StreamGate
    include HTTP::Handler

    def initialize(@authenticator : Authenticator, @stream : Stream::Upgrader?)
    end

    def call(context : HTTP::Server::Context) : Nil
      call = context.api_call
      return call_next(context) unless call.path == "/stream" && context.request.method == "GET"

      call.stream = true
      principal = @authenticator.authenticate(context) || raise Unauthenticated.new
      raise Forbidden.new("Set up two-factor authentication first.", "mfa_enrolment_required") if principal.enrolling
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
