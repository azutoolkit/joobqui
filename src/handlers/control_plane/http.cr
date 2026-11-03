require "azu"
require "crypto/subtle"
require "../../services/control_plane/tenancy"
require "../../services/control_plane/redis_transport"
require "../../services/control_plane/redis_runtime"
require "../../services/control_plane/bounded_json"
require "../../services/control_plane/job_ports"
require "../../endpoints/control_plane/health_endpoint"
require "../static_ui_handler"

class HTTP::Server::Context
  property joobqui_metrics_authenticated : Bool = false
end

module JoobQUI::ControlPlane
  class OperationsHandler
    include HTTP::Handler

    def initialize(@readiness : JoobQPro::Tenancy::Readiness, @metrics_token : String, @redis_metrics : MetricsSource? = nil); end

    def call(context : HTTP::Server::Context) : Nil
      response = context.response
      response.headers["Cache-Control"] = "no-store"
      return call_next(context) unless {"/health/live", "/health/ready", "/metrics", "/"}.includes?(context.request.path)
      unless {"GET", "HEAD"}.includes?(context.request.method)
        response.status_code = 404
        return
      end
      case context.request.path
      when "/health/live"
        HealthLiveEndpoint.new.call(context)
      when "/health/ready"
        HealthReadyEndpoint.new(@readiness).call(context)
      when "/metrics"
        MetricsEndpoint.new(@readiness, @metrics_token, @redis_metrics).call(context)
      when "/"
        RootRedirectEndpoint.new.call(context)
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

    def call(context : HTTP::Server::Context) : Nil
      call_next(context)
    rescue ex : ApiFailure
      respond(context, ex.http_status, ex.code, ex.details)
    rescue
      respond(context, 503, "control_plane_unavailable")
    end

    private def respond(context, status, code, details : JSON::Any? = nil)
      context.response.status_code = status
      context.response.content_type = "application/json"
      context.response.headers["Cache-Control"] = "no-store"
      context.response.headers["Retry-After"] = "60" if status == 429
      context.response.headers["WWW-Authenticate"] = "Bearer" if status == 401
      error = {"code" => JSON::Any.new(code)}
      error["details"] = details if details
      context.response << {error: error}.to_json
    end
  end

  def self.handlers(readiness : JoobQPro::Tenancy::Readiness, token : String) : Array(HTTP::Handler)
    [Azu::Handler::RequestId.new, RequestLog.new, OperationsHandler.new(readiness, token), JoobQUI::Api::StaticUi.new("public/ui")] of HTTP::Handler
  end
end
