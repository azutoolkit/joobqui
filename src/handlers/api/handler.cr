require "http"
require "log"
require "uuid"
require "./rescuer"
require "./audit_recorder"

module JoobQUI::Api
  # Serves `/api/v1/*` as one HTTP handler (JSON in, JSON out). It owns the constants the API's rules are written in and
  # builds the chain that applies them, outermost first:
  #
  #   RequestId       Azu's: the request id, on the request, the response and Azu's request context
  #   AuditRecorder   records state-changing calls once they are answered
  #   (Azu's scope)   `App#dispatcher` opens it here: the clock, and the response reported once it is answered (the metrics)
  #   Rescuer         turns what is raised below into the error envelope
  #   Authentication  Azu's: who is calling; strangers only reach the public routes
  #   (Azu's router)  ends the chain: 404/405, role, second-factor enrolment, CSRF, then the endpoint
  #
  # The order matters: the audit row and the metrics see the final status, whatever raised it.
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

    # `config` is the API's private Azu configuration: the resources have registered their endpoints on its router, and
    # `app` is the `Azu::App` around it (the OpenAPI document is built from it).
    def initialize(config : Azu::Configuration, app : Azu::App, authenticator : Authenticator, stream : Stream::Gate? = nil,
                   requests : Metrics::Requests = Metrics::Requests.new, audit : AuditLog = NoAuditLog.new,
                   audit_throttle : AuditThrottle = OpenAuditThrottle.new)
      recorder = AuditRecorder.new(audit, audit_throttle)
      config.auth.authenticator = AzuAuthenticator.new(authenticator)
      # Runs before Azu's own hooks. It notes who is calling and which route matched, so the metrics and the audit row carry
      # its pattern even when a later check refuses the call. Azu's authentication stage skips the public routes, but the API
      # still wants to know a caller who sent valid credentials there: the audit row names them, and a bearer token is exempt
      # from the CSRF header (Azu's guard, which runs after this hook, reads the principal set here).
      config.router.before_dispatch do |context, route|
        principal = context.principal? || authenticator.authenticate(context)
        context.principal = principal if principal
        if stream && route.method.web_socket?
          raise Unavailable.new("Too many live connections; try again shortly.") if stream.full?

          context.joobqui_stream_session = stream.session(principal.as?(Principal) || raise Unauthenticated.new)
        end
      end
      # An unknown path or verb is the API's own 404/405 in the envelope; Azu lists the verbs the path does answer.
      config.router.not_found = ->(context : HTTP::Server::Context) { raise NotFound.new("No such endpoint: #{context.request.method} #{Handler.path(context)}") }
      config.router.method_not_allowed = ->(_context : HTTP::Server::Context, allowed : Array(String)) { raise MethodNotAllowed.new(allowed) }
      # The live feed: a WebSocket route like any other (authentication, the viewer role and the second-factor gate are
      # Azu's), run by `StreamChannel`. Without a stream, the path is not a route.
      config.router.ws("#{PREFIX}/stream", StreamChannel) if stream
      # Counts each call once its response is reported (the scope below reports it): method, route, status, duration. The
      # live stream is one long connection, not a request: it would only skew the durations.
      config.on_response do |event|
        next if event.method == "GET" && event.path == "#{PREFIX}/stream"

        # The router names the route before any check runs, so a call refused later (role, CSRF) keeps its pattern; a 404, a
        # 405 and a call refused before routing have none, and must not tell a stranger which routes exist.
        pattern = event.route_pattern.try { |matched| matched.lchop?(PREFIX) } || "unmatched"
        requests.observe(event.method, pattern, event.status, event.duration.total_seconds)
      end
      # Azu's own scope comes first (the clock, `Azu.current_config`, the reported response) and its router ends the chain.
      @chain = app.dispatcher([
        # The caller's request id is kept only if it is short and plain (64 characters of letters, digits and ._:-);
        # anything else could carry control characters into the log, and gets a fresh id.
        Azu::Handler::RequestId.new(strict: true, max_length: 64),
        recorder,
        Rescuer.new(Log),
        Azu::Handler::Authentication.new(nil, config),
      ] of HTTP::Handler)
    end

    def call(context : HTTP::Server::Context) : Nil
      path = context.request.path
      return call_next(context) unless path == PREFIX || path.starts_with?("#{PREFIX}/")

      context.response.headers["Cache-Control"] = "no-store"
      @chain.call(context)
    end

    # The request id `Azu::Handler::RequestId` put on the response: the client's if short and plain, otherwise a fresh one.
    def self.request_id(context : HTTP::Server::Context) : String
      context.response.headers["X-Request-ID"]
    end

    # The path below the prefix.
    def self.path(context : HTTP::Server::Context) : String
      context.request.path[PREFIX.size..]
    end

    # Who is calling, if anyone: set by Azu's authentication stage, or by the routing hook for a public route.
    def self.principal(context : HTTP::Server::Context) : Principal?
      context.principal?.try(&.as?(Principal))
    end
  end
end
