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

    # What the audit log needs to know about a request once it is over.
    private class Trace
      property principal : Principal?
      property request : Request?
    end

    # Column widths of the audit log: a long path is cut, not refused.
    AUDIT_ACTION_MAX = 100
    AUDIT_TARGET_MAX = 500

    def initialize(@router : Router, @authenticator : Authenticator, @stream : Stream::Upgrader? = nil, @audit : AuditLog = NoAuditLog.new)
    end

    def call(context : HTTP::Server::Context) : Nil
      path = context.request.path
      return call_next(context) unless path == PREFIX || path.starts_with?("#{PREFIX}/")

      request_id = context.request.headers["X-Request-Id"]?.presence || UUID.random.to_s
      context.response.headers["X-Request-Id"] = request_id
      context.response.headers["Cache-Control"] = "no-store"
      trace = Trace.new
      serve(context, path[PREFIX.size..], request_id, trace)
      audit(context, path[PREFIX.size..], request_id, trace)
    end

    private def serve(context : HTTP::Server::Context, path : String, request_id : String, trace : Trace) : Nil
      method = context.request.method
      return stream(context) if path == "/stream" && method == "GET"

      principal = @authenticator.authenticate(context)
      trace.principal = principal
      raise Unauthenticated.new unless principal || public?(method, path) # before routing: a stranger cannot probe which routes exist

      action, params, needed = @router.route(method, path)
      raise Forbidden.new("This needs the #{needed.wire} role.", "forbidden_role") if principal && !principal.role.at_least?(needed)

      guard_csrf(context, principal)
      request = Request.new(context, params)
      principal.try { |p| request.principal = p }
      trace.request = request
      action.call(request).write_to(context)
    rescue ex : Error
      write_error(context, ex, request_id)
    rescue ex : Redis::Error
      Log.error(exception: ex) { "Redis failed in #{context.request.method} #{context.request.path}" }
      write_error(context, Unavailable.new("The data store is not answering; try again."), request_id)
    rescue ex
      Log.error(exception: ex) { "Unhandled error in #{context.request.method} #{context.request.path}" }
      write_error(context, Error.new(500, "internal_error", "Something went wrong."), request_id)
    end

    # Every state-changing call is recorded: who (the principal, or the name a sign-in tried), what, and how it ended.
    # Reads are not. Strangers' calls are not either, unless the route names them (sign-in, sign-up), so anyone on
    # the internet cannot fill the log. Bodies and query strings never reach it. Writing is `AuditLog#record`, which
    # logs a failure and carries on.
    private def audit(context : HTTP::Server::Context, path : String, request_id : String, trace : Trace) : Nil
      method = context.request.method
      return if SAFE.includes?(method) || path == "/stream"

      note = trace.request.try(&.note)
      principal = trace.principal
      return unless principal || note

      status = context.response.status_code
      outcome = status < 400 ? "success" : (status == 403 ? "denied" : "failure")
      actor = (note.try(&.actor) || principal.try(&.name) || "anonymous")[0, 255]
      role = note.try(&.role) || principal.try(&.role)
      @audit.record(AuditEvent.new(0_i64, Time.utc.to_unix_ms, actor, role.try(&.wire) || "", Request.new(context, {} of String => String).client,
        (note.try(&.action) || "#{method} #{path}")[0, AUDIT_ACTION_MAX], (note.try(&.target) || path)[0, AUDIT_TARGET_MAX], note.try(&.detail).try(&.[0, 255]),
        outcome, request_id))
    rescue ex
      Log.error(exception: ex) { "AUDIT EVENT LOST: could not describe #{context.request.method} #{context.request.path} (request #{request_id})" }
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
