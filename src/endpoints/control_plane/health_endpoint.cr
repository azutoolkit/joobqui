require "azu"
require "crypto/subtle"
require "../../responses/control_plane/json_response"
require "../../services/control_plane/tenancy"
require "../../services/control_plane/redis_runtime"

module JoobQUI::ControlPlane
  struct HealthLiveEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      JsonResponse.new(%({"status":"alive"}))
    end
  end

  struct HealthReadyEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    def initialize(@readiness : JoobQPro::Tenancy::Readiness)
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      ready = @readiness.ready?
      JsonResponse.new({status: ready ? "ready" : "unavailable"}.to_json, status: ready ? 200 : 503)
    end
  end

  struct MetricsEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    def initialize(
      @readiness : JoobQPro::Tenancy::Readiness,
      @metrics_token : String,
      @redis_metrics : MetricsSource? = nil,
    )
    end

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      offered = context.request.headers["Authorization"]?.to_s
      unless context.joobqui_metrics_authenticated || (!@metrics_token.empty? && Crypto::Subtle.constant_time_compare(offered, "Bearer #{@metrics_token}"))
        return JsonResponse.new("", status: 401, content_type: "", headers: {"WWW-Authenticate" => "Bearer"})
      end
      body = "# TYPE joobqui_control_ready gauge\njoobqui_control_ready #{@readiness.ready? ? 1 : 0}\n" + @redis_metrics.try(&.render).to_s
      JsonResponse.new(body, content_type: "text/plain; version=0.0.4")
    end
  end

  struct RootRedirectEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    private def check_contract?(request : HTTP::Request) : Bool
      false
    end

    def call : JsonResponse
      JsonResponse.new("", status: 302, content_type: "", headers: {"Location" => "/ui/"})
    end
  end
end
