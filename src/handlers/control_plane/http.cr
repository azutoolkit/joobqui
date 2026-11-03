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
        RootRedirectEndpoint.new("/ui/documentation").call(context)
      else
        call_next(context)
      end
    end
  end

  class RequestLog
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      started = Time.instant
      call_next(context)
    ensure
      # Do not log URL paths, queries, bodies or exception messages.
      STDOUT.puts({time: Time.utc.to_rfc3339, event: "http_request", request_id: context.response.headers["X-Request-ID"]?, status: context.response.status_code, duration_ms: (Time.instant - (started || Time.instant)).total_milliseconds.round(2)}.to_json)
    end
  end

  class RequestBodyLimiter
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      if context.request.path.starts_with?("/v1/") && %w[POST PUT PATCH DELETE].includes?(context.request.method) && (context.request.method != "DELETE" || (context.request.headers["Content-Length"]?.try(&.to_i64?) || 0_i64) > 0 || context.request.headers.has_key?("Transfer-Encoding"))
        raise ApiFailure.new(415, "unsupported_media_type") unless context.request.headers["Content-Type"]?.to_s.split(';').first.strip.downcase == "application/json"
        if body = context.request.body
          operations = /\A\/v1\/environments\/[0-9a-fA-F-]{36}\/console\//.matches?(context.request.path)
          limit = operations ? 262_144 : 65_536
          text = IO::Memory.new
          IO.copy(body, text, limit + 1)
          raise ApiFailure.new(413, "request_too_large") if text.size > limit
          raise ApiFailure.new(422, "json_too_deep") if !operations && BoundedJSON.depth(text.to_s) > 24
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
    rescue
      self.class.respond(context, 503, "control_plane_unavailable")
    end
  end

  def self.handlers(readiness : JoobQPro::Tenancy::Readiness, token : String) : Array(HTTP::Handler)
    [Azu::Handler::RequestId.new, RequestLog.new, OperationsHandler.new(readiness, token), JoobQUI::Api::StaticUi.new("public/ui")] of HTTP::Handler
  end
end
