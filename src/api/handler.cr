require "http"
require "log"
require "uuid"

module JoobQUI::Api
  # Serves `/api/v1/*` as a plain HTTP handler (JSON in, JSON out): routing, authentication, the CSRF
  # guard and the error envelope live here, so actions only deal with their own work.
  class Handler
    include HTTP::Handler

    Log = ::Log.for("joobqui.api")

    PREFIX = "/api/v1"
    SAFE   = %w[GET HEAD OPTIONS]
    PUBLIC = ["GET /capabilities", "POST /session", "POST /accounts", "POST /password/forgot", "POST /password/reset", "POST /email/verify", "POST /email/resend", "GET /openapi.json", "POST /session/mfa", "GET /auth/oidc/start", "GET /auth/oidc/callback"]
    # What a session may do while its account still has to set up a second factor (`JOOBQUI_MFA_REQUIRED_ROLES`): see who it
    # is, sign out, and enrol. Everything else is refused until it has.
    ENROLMENT   = ["GET /session", "DELETE /session", "GET /mfa", "POST /mfa/setup", "POST /mfa/enable"]
    CSRF_HEADER = "X-Requested-With"
    CSRF_VALUE  = "joobqui"

    # A request id from the caller is kept only if it is short and plain; anything else could carry control
    # characters or a novel into the log.
    REQUEST_ID = /\A[A-Za-z0-9_.\-]{1,64}\z/

    def initialize(@router : Router, @authenticator : Authenticator, @stream : Stream::Upgrader? = nil,
                   @requests : Metrics::Requests = Metrics::Requests.new, @audit : AuditLog = NoAuditLog.new,
                   @audit_throttle : AuditThrottle = OpenAuditThrottle.new)
    end

    def call(context : HTTP::Server::Context) : Nil
      path = context.request.path
      return call_next(context) unless path == PREFIX || path.starts_with?("#{PREFIX}/")

      offered = context.request.headers["X-Request-Id"]?
      request_id = offered && REQUEST_ID.matches?(offered) ? offered : UUID.random.to_s
      context.response.headers["X-Request-Id"] = request_id
      context.response.headers["Cache-Control"] = "no-store"
      started = Time.instant
      route = Matched.new
      serve(context, path[PREFIX.size..], request_id, route)
      # The live stream is one long connection, not a request: it would only skew the durations. The duration is taken
      # before the audit write, so the metrics show the action's time, not the audit write's (the caller waits for both).
      @requests.observe(context.request.method, route.pattern, context.response.status_code, (Time.instant - started).total_seconds) unless route.stream?
      audit(context, path[PREFIX.size..], request_id, route)
    end

    # What `serve` learned about the route, for the metrics labels. A call refused before routing (no credentials)
    # stays "unmatched": it must not tell a stranger which routes exist.
    private class Matched
      property pattern = "unmatched"
      property? stream = false
      property principal : Principal?
      property request : Request?
    end

    private def serve(context : HTTP::Server::Context, path : String, request_id : String, matched : Matched) : Nil
      method = context.request.method
      if path == "/stream" && method == "GET"
        matched.stream = true
        return stream(context)
      end

      principal = @authenticator.authenticate(context)
      matched.principal = principal
      raise Unauthenticated.new unless principal || public?(method, path) # before routing: a stranger cannot probe which routes exist

      action, params, needed, matched.pattern = @router.route(method, path)
      raise Forbidden.new("This needs the #{needed.wire} role.", "forbidden_role") if principal && !principal.role.at_least?(needed)
      if principal.try(&.enrolling) && !ENROLMENT.includes?("#{method} #{matched.pattern}") && !public?(method, path)
        raise Forbidden.new("Set up two-factor authentication first: this account must have it before it can do anything else.", "mfa_enrolment_required")
      end

      guard_csrf(context, principal)
      request = Request.new(context, params)
      principal.try { |p| request.principal = p }
      request.intent = ->(note : AuditNote) { intent(context, path, request_id, principal, note) }
      matched.request = request
      action.call(request).write_to(context)
    rescue ex : Error
      matched.pattern = ex.pattern || matched.pattern if ex.is_a?(MethodNotAllowed)
      write_error(context, ex, request_id)
    rescue ex : ::Redis::Error
      Log.error(exception: ex) { "Redis failed in #{context.request.method} #{Api.clean(context.request.path, 200)}" }
      write_error(context, Unavailable.new("The data store is not answering; try again."), request_id)
    rescue ex
      Log.error(exception: ex) { "Unhandled error in #{context.request.method} #{Api.clean(context.request.path, 200)}" }
      write_error(context, Error.new(500, "internal_error", "Something went wrong."), request_id)
    end

    # Every state-changing call is recorded: who (the principal, or the name a sign-in tried), what, and how it ended.
    # Reads are not. Bodies and query strings never reach the log. Writing is `AuditLog#record`, which logs a failure
    # and carries on; the few actions that must not happen unrecorded write an intent row first (see `intent`).
    #
    # Strangers cannot grow the log without limit: a call from nobody (a failed sign-in, a sign-up) is recorded for at
    # most `AuditThrottle::LIMIT` a minute per client, then one `audit.rate_limited` row says so; throttled (429)
    # attempts are not recorded at all. Calls by signed-in callers are never throttled.
    private def audit(context : HTTP::Server::Context, path : String, request_id : String, matched : Matched) : Nil
      method = context.request.method
      return if matched.stream?

      note = matched.request.try(&.note)
      # Reads are not recorded, unless the route named itself: the single sign-on callback is a GET that signs someone in.
      return if SAFE.includes?(method) && note.nil?

      principal = matched.principal
      status = context.response.status_code
      return if (principal.nil? && note.nil?) || status == 429

      outcome = note.try(&.outcome) || (status < 400 ? "success" : (status == 403 ? "denied" : "failure"))
      if principal.nil? && outcome != "success"
        client = Request.new(context, {} of String => String).client
        case @audit_throttle.admit(client)
        in .drop? then return
        in .over?
          @audit.record("system", "", client, "audit.rate_limited", client, "more than #{AuditThrottle::LIMIT} unauthenticated events a minute", "failure", request_id)
          return
        in .allow?
        end
      end
      @audit.record(event(context, path, request_id, principal, note, outcome))
    rescue ex
      Log.error(exception: ex) { "AUDIT EVENT LOST: could not describe #{context.request.method} #{Api.clean(context.request.path, 200)} (request #{request_id})" }
    end

    private def event(context : HTTP::Server::Context, path : String, request_id : String, principal : Principal?, note : AuditNote?, outcome : String) : AuditEvent
      actor = note.try(&.actor) || principal.try(&.name) || "anonymous"
      actor = "attempt:#{actor}" if principal.nil? && !(note.try(&.verified?))
      role = note.try(&.role) || principal.try(&.role)
      AuditEvent.new(0_i64, Time.utc.to_unix_ms, actor, role.try(&.wire) || "", Request.new(context, {} of String => String).client,
        note.try(&.action) || "#{context.request.method} #{path}", note.try(&.target) || path, note.try(&.detail), outcome, request_id)
    end

    # The row written before an action that must not happen unrecorded (creating or revoking a token, demoting or
    # deactivating an account). If it cannot be written the action is refused: the caller gets 503 and nothing changed.
    private def intent(context : HTTP::Server::Context, path : String, request_id : String, principal : Principal?, note : AuditNote) : Nil
      @audit.write(AuditLog.sanitize(event(context, path, request_id, principal, note, "pending")))
    rescue ex
      Log.error(exception: ex) { "AUDIT EVENT LOST: refusing #{note.action} because its intent could not be recorded (request #{request_id})" }
      raise Unavailable.new("The audit log is not answering, so this was not done. Try again.")
    end

    # `/capabilities/` and `//capabilities` route like `/capabilities`, so they are as public as it is.
    private def public?(method : String, path : String) : Bool
      PUBLIC.includes?("#{method} /#{path.split('/', remove_empty: true).join('/')}")
    end

    # The live feed: same authentication, then hand the connection to the WebSocket handler.
    private def stream(context : HTTP::Server::Context) : Nil
      principal = @authenticator.authenticate(context) || raise Unauthenticated.new
      raise Forbidden.new("Set up two-factor authentication first.", "mfa_enrolment_required") if principal.enrolling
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
