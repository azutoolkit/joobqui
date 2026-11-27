module JoobQUI::ControlPlane
  class OperationsHandler
    include HTTP::Handler

    def initialize(@readiness : JoobQPro::Tenancy::Readiness, @metrics_token : String, @redis_metrics : MetricsSource? = nil); end

    def call(context : HTTP::Server::Context) : Nil
      response = context.response
      response.headers["Cache-Control"] = "no-store"
      return call_next(context) unless {"/health/live", "/health/ready", "/metrics", "/", "/documentation"}.includes?(context.request.path)
      unless {"GET", "HEAD"}.includes?(context.request.method)
        response.status_code = 404
        return
      end
      case context.request.path
      when "/health/live"
        HealthLiveEndpoint.new("alive").call(context)
      when "/health/ready"
        HealthReadyEndpoint.new(@readiness).call(context)
      when "/metrics"
        MetricsEndpoint.new(@readiness, @metrics_token, @redis_metrics).call(context)
      when "/"
        RootRedirectEndpoint.new("/ui/").call(context)
      when "/documentation"
        RootRedirectEndpoint.new("https://www.joobq.io/docs/").call(context)
      else
        call_next(context)
      end
    end
  end

  # One JSON line per request, only when it is worth reading. `JOOBQUI_REQUEST_LOG` picks the lowest level printed:
  # `warn` (the default) prints 5xx answers (`error`), and 4xx answers other than 404 or a request slower than
  # `JOOBQUI_SLOW_REQUEST_MS` (default 2000) (`warn`); `info` prints every request; `error` only 5xx; `off` nothing.
  # Render's own request log still has every request with its path and status.
  class RequestLog
    include HTTP::Handler

    LEVELS = {"info" => 0, "warn" => 1, "error" => 2, "off" => 3}

    getter threshold : Int32
    getter slow_ms : Float64

    def initialize(env = ENV)
      @threshold = LEVELS[env["JOOBQUI_REQUEST_LOG"]?.to_s.strip.downcase]? || LEVELS["warn"]
      @slow_ms = (env["JOOBQUI_SLOW_REQUEST_MS"]?.try(&.to_f?) || 2000.0).clamp(1.0, 600_000.0)
    end

    def self.level(status : Int32, duration_ms : Float64, slow_ms : Float64) : String
      return "error" if status >= 500
      return "warn" if (status >= 400 && status != 404) || duration_ms >= slow_ms
      "info"
    end

    def call(context : HTTP::Server::Context) : Nil
      started = Time.instant
      call_next(context)
    ensure
      if @threshold < LEVELS["off"]
        duration = (Time.instant - (started || Time.instant)).total_milliseconds.round(2)
        status = context.response.status_code
        level = self.class.level(status, duration, @slow_ms)
        # Do not log URL paths, queries, bodies or exception messages.
        if LEVELS[level] >= @threshold
          STDOUT.puts({time: Time.utc.to_rfc3339, level: level, event: "http_request", request_id: context.response.headers["X-Request-ID"]?, status: status, duration_ms: duration}.to_json)
        end
      end
    end
  end

  class RequestBodyLimiter
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      if context.request.path.starts_with?("/v1/") && %w[POST PUT PATCH DELETE].includes?(context.request.method) && (context.request.method != "DELETE" || (context.request.headers["Content-Length"]?.try(&.to_i64?) || 0_i64) > 0 || context.request.headers.has_key?("Transfer-Encoding"))
        raise ApiFailure.new(415, "unsupported_media_type") unless context.request.headers["Content-Type"]?.to_s.split(';').first.strip.downcase == "application/json"
        if body = context.request.body
          limit = 65_536
          text = IO::Memory.new
          IO.copy(body, text, limit + 1)
          raise ApiFailure.new(413, "request_too_large") if text.size > limit
          raise ApiFailure.new(422, "json_too_deep") if BoundedJSON.depth(text.to_s) > 24
          context.request.body = text.to_s
        end
      end
      call_next(context)
    end
  end

  class ApiBoundary
    include HTTP::Handler

    def self.render_azu_error(context : HTTP::Server::Context, ex : Azu::Response::Error) : Nil
      case ex
      when ApiFailure
        respond(context, ex.http_status, ex.code, ex.details)
      when Azu::Response::ValidationError
        code = ex.errors.first?.presence || ex.code || "invalid_request"
        respond(context, 422, code, ex.details)
      when Azu::Response::BadRequest
        respond(context, 422, ex.code || "invalid_request", ex.details)
      when Azu::Response::PayloadTooLarge
        respond(context, 413, "request_too_large")
      when Azu::Response::UnsupportedMediaType
        respond(context, 415, "unsupported_media_type")
      when Azu::Response::AuthenticationError
        respond(context, 401, ex.code || "unauthenticated", ex.details)
      when Azu::Response::AuthorizationError
        respond(context, 403, ex.code || "forbidden_role", ex.details)
      else
        respond(context, ex.status_code, ex.code || "control_plane_unavailable", ex.details)
      end
    end

    def self.respond(context : HTTP::Server::Context, status : Int32, code : String, details : JSON::Any? = nil) : Nil
      context.response.status_code = status
      context.response.content_type = "application/json"
      context.response.headers["Cache-Control"] = "no-store"
      context.response.headers["Retry-After"] = "60" if status == 429
      context.response.headers["WWW-Authenticate"] = "Bearer" if status == 401
      error = {"code" => JSON::Any.new(code)}
      error["details"] = details if details
      context.response << {error: error}.to_json
    end

    def call(context : HTTP::Server::Context) : Nil
      call_next(context)
    rescue ex : Azu::Response::Error
      self.class.render_azu_error(context, ex)
    rescue ex
      self.class.report(context, ex)
      self.class.respond(context, 503, "control_plane_unavailable")
    end

    # One line per unexpected failure, so a 503 in the request log can be traced to its cause by request id. The
    # exception's message is left out, as in the request log: it can quote a value from the request or a connection
    # string. The class and where it was raised are enough to find it.
    def self.report(context : HTTP::Server::Context, ex : Exception, io : IO = STDOUT) : Nil
      # The innermost frames, without the binary's path. The first ones are the raise itself.
      frames = (ex.backtrace? || [] of String).reject(&.includes?("CallStack")).first(12).map(&.sub(/\A\S+ in /, ""))
      io.puts({time: Time.utc.to_rfc3339, level: "error", event: "unhandled_exception",
               request_id: context.response.headers["X-Request-ID"]?, exception: ex.class.name, frames: frames}.to_json)
    rescue
      # Reporting must never replace the answer.
    end
  end

  # The portal's browser policy: the console is same-origin only and is never framed (it approves device codes,
  # manages billing and platform administration, all targets for clickjacking). Checkout and the billing portal are
  # reached by navigation, which a content security policy does not restrict. HSTS in production only.
  CONTENT_SECURITY_POLICY = [
    "default-src 'self'",
    "script-src 'self'", # completed with the hashes of the build's inline scripts (ScriptPolicy)
    "style-src 'self' 'unsafe-inline'",
    "img-src 'self' data:",
    "font-src 'self' data:", # the build inlines small font files as data: addresses
    "connect-src 'self'",
    "base-uri 'self'",
    "object-src 'none'",
    "frame-ancestors 'none'",
  ]

  # Where the image keeps the built console (the Dockerfile copies it there).
  UI_DIR = "public/ui"

  # The directory the console is served from: `JOOBQUI_UI_DIR`, else the image's. The file handler and the script
  # policy both ask here: a policy computed from another directory carries the hashes of another build (or none),
  # and the browser then blocks the scripts of the page it was sent with.
  def self.ui_dir(env = ENV) : String
    env["JOOBQUI_UI_DIR"]?.try(&.strip.presence) || UI_DIR
  end

  def self.content_security_policy(ui_dir : String = ControlPlane.ui_dir) : String
    JoobQUI::ScriptPolicy.apply(CONTENT_SECURITY_POLICY, ui_dir)
  end

  def self.security_headers(env = ENV, ui_dir : String = ControlPlane.ui_dir(env)) : Azu::Handler::SecurityHeaders
    Azu::Handler::SecurityHeaders.new(
      frame_options: "DENY",
      content_security_policy: content_security_policy(ui_dir),
      hsts: env["CRYSTAL_ENV"]? == "production",
      cross_origin_opener_policy: nil,
      cross_origin_resource_policy: nil)
  end

  def self.handlers(readiness : JoobQPro::Tenancy::Readiness, token : String) : Array(HTTP::Handler)
    [Azu::Handler::RequestId.new, RequestLog.new, OperationsHandler.new(readiness, token), JoobQUI::Api::StaticUi.new(ui_dir)] of HTTP::Handler
  end
end
