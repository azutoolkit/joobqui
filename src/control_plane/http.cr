require "azu"
require "crypto/subtle"
require "./tenancy"
require "./redis_transport"
require "./redis_runtime"
require "../handlers/static_ui_handler"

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
        response.content_type = "application/json"
        response << %({"status":"alive"}) unless context.request.method == "HEAD"
      when "/health/ready"
        ready = @readiness.ready?
        response.status_code = ready ? 200 : 503
        response.content_type = "application/json"
        response << {status: ready ? "ready" : "unavailable"}.to_json unless context.request.method == "HEAD"
      when "/metrics"
        offered = context.request.headers["Authorization"]?.to_s
        unless context.joobqui_metrics_authenticated || (!@metrics_token.empty? && Crypto::Subtle.constant_time_compare(offered, "Bearer #{@metrics_token}"))
          response.status_code = 401
          response.headers["WWW-Authenticate"] = "Bearer"
          return
        end
        response.content_type = "text/plain; version=0.0.4"
        response << "# TYPE joobqui_control_ready gauge\njoobqui_control_ready #{@readiness.ready? ? 1 : 0}\n" unless context.request.method == "HEAD"
        response << @redis_metrics.try(&.render).to_s unless context.request.method == "HEAD"
      when "/"
        response.status_code = 302
        response.headers["Location"] = "/ui/"
      else
        # No legacy /api/v1 routes or engine singleton can be reached here.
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

  def self.handlers(readiness : JoobQPro::Tenancy::Readiness, token : String) : Array(HTTP::Handler)
    [Azu::Handler::RequestId.new, RequestLog.new, OperationsHandler.new(readiness, token), JoobQUI::Api::StaticUi.new("public/ui")] of HTTP::Handler
  end
end
