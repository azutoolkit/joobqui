require "http"
require "log"
require "uuid"

module JoobQUI::Api
  # Serves `/api/v1/*` as a plain HTTP handler (JSON in, JSON out): routing, authentication, the CSRF
  # guard and the error envelope live here, so actions only deal with their own work.
  class Handler
    include HTTP::Handler

    Log = ::Log.for("joobqui.api")

    PREFIX      = "/api/v1"
    SAFE        = %w[GET HEAD OPTIONS]
    PUBLIC      = ["GET /capabilities", "POST /session", "POST /accounts"]
    CSRF_HEADER = "X-Requested-With"
    CSRF_VALUE  = "joobqui"

    def initialize(@router : Router, @authenticator : Authenticator, @stream : Stream::Upgrader? = nil,
                   @requests : Metrics::Requests = Metrics::Requests.new)
    end

    def call(context : HTTP::Server::Context) : Nil
      path = context.request.path
      return call_next(context) unless path == PREFIX || path.starts_with?("#{PREFIX}/")

      request_id = context.request.headers["X-Request-Id"]?.presence || UUID.random.to_s
      context.response.headers["X-Request-Id"] = request_id
      context.response.headers["Cache-Control"] = "no-store"
      started = Time.instant
      route = Matched.new
      serve(context, path[PREFIX.size..], request_id, route)
      # The live stream is one long connection, not a request: it would only skew the durations.
      return if route.stream?

      @requests.observe(context.request.method, route.pattern, context.response.status_code, (Time.instant - started).total_seconds)
    end

    # What `serve` learned about the route, for the metrics labels. A call refused before routing (no credentials)
    # stays "unmatched": it must not tell a stranger which routes exist.
    private class Matched
      property pattern = "unmatched"
      property? stream = false
    end

    private def serve(context : HTTP::Server::Context, path : String, request_id : String, matched : Matched) : Nil
      method = context.request.method
      if path == "/stream" && method == "GET"
        matched.stream = true
        return stream(context)
      end

      principal = @authenticator.authenticate(context)
      raise Unauthenticated.new unless principal || public?(method, path) # before routing: a stranger cannot probe which routes exist

      action, params, needed, matched.pattern = @router.route(method, path)
      raise Forbidden.new("This needs the #{needed.wire} role.", "forbidden_role") if principal && !principal.role.at_least?(needed)

      guard_csrf(context, principal)
      request = Request.new(context, params)
      principal.try { |p| request.principal = p }
      action.call(request).write_to(context)
    rescue ex : Error
      matched.pattern = ex.pattern || matched.pattern if ex.is_a?(MethodNotAllowed)
      write_error(context, ex, request_id)
    rescue ex : Redis::Error
      Log.error(exception: ex) { "Redis failed in #{context.request.method} #{context.request.path}" }
      write_error(context, Unavailable.new("The data store is not answering; try again."), request_id)
    rescue ex
      Log.error(exception: ex) { "Unhandled error in #{context.request.method} #{context.request.path}" }
      write_error(context, Error.new(500, "internal_error", "Something went wrong."), request_id)
    end

    # `/capabilities/` and `//capabilities` route like `/capabilities`, so they are as public as it is.
    private def public?(method : String, path : String) : Bool
      PUBLIC.includes?("#{method} /#{path.split('/', remove_empty: true).join('/')}")
    end

    # The live feed: same authentication, then hand the connection to the WebSocket handler.
    private def stream(context : HTTP::Server::Context) : Nil
      principal = @authenticator.authenticate(context) || raise Unauthenticated.new
      guard_origin(context) if principal.cookie

      upgrader = @stream || raise NotFound.new("The live stream is not enabled")
      upgrader.call(context, principal)
    end

    # Cookie sessions are sent by browsers on cross-site requests; a custom header is not, so requiring
    # it on every state-changing call (and on sign-in) closes that door. Bearer tokens are exempt.
    private def guard_csrf(context : HTTP::Server::Context, principal : Principal?) : Nil
      return if SAFE.includes?(context.request.method)
      return if principal && !principal.cookie
      return if context.request.headers[CSRF_HEADER]? == CSRF_VALUE

      raise Forbidden.new("Send the #{CSRF_HEADER}: #{CSRF_VALUE} header on state-changing requests.", "csrf")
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

    private def write_error(context : HTTP::Server::Context, error : Error, request_id : String) : Nil
      context.response.status_code = error.http_status
      context.response.content_type = "application/json"
      context.response.headers["Allow"] = error.message.to_s.sub("Allowed: ", "") if error.is_a?(MethodNotAllowed)
      context.response.headers["Retry-After"] = error.retry_after.to_s if error.is_a?(TooManyRequests)
      context.response.print({error: {code: error.code, message: error.message, details: error.details, request_id: request_id}}.to_json)
    end
  end
end
