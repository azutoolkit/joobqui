module JoobQUI::ControlPlane
  struct HealthLiveEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::HealthStatus))

    get "/health/live"
    public!
    summary "Liveness probe"

    def initialize(@status : String)
    end

    def call : Json(Views::HealthStatus)
      Json(Views::HealthStatus).new(Views::HealthStatus.new(@status))
    end
  end

  struct HealthReadyEndpoint
    include Azu::Endpoint(Azu::Request, Json(Views::HealthStatus))

    get "/health/ready"
    public!
    summary "Readiness probe"

    def initialize(@readiness : JoobQPro::Tenancy::Readiness?)
    end

    def call : Json(Views::HealthStatus)
      ready = @readiness.try(&.ready?) || false
      Json(Views::HealthStatus).new(Views::HealthStatus.new(ready ? "ready" : "unavailable"), status: ready ? 200 : 503)
    end
  end

  struct MetricsEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    get "/metrics"
    public!
    summary "Prometheus metrics scrape endpoint"

    def initialize(
      @readiness : JoobQPro::Tenancy::Readiness?,
      @metrics_token : String,
      @redis_metrics : MetricsSource? = nil,
    )
    end

    def call : JsonResponse
      offered = header["Authorization"]?.to_s
      token = offered.starts_with?("Bearer ") ? offered.byte_slice(7) : ""
      authenticated = if token.includes?('.') && (runtime = Identity::Runtime.current)
                        pair = runtime.machine(token, "metrics") || return JsonResponse.new("", status: 401, content_type: "", headers: {"WWW-Authenticate" => "Bearer"})
                        raise ApiFailure.new(403, "insufficient_scope") unless pair[1].organization_id.nil? && pair[0].scope?("metrics:read")
                        true
                      else
                        !@metrics_token.empty? && Crypto::Subtle.constant_time_compare(offered, "Bearer #{@metrics_token}")
                      end
      unless authenticated
        return JsonResponse.new("", status: 401, content_type: "", headers: {"WWW-Authenticate" => "Bearer"})
      end
      body = "# TYPE joobqui_control_ready gauge\njoobqui_control_ready #{@readiness.try(&.ready?) ? 1 : 0}\n" + @redis_metrics.try(&.render).to_s
      JsonResponse.new(body, content_type: "text/plain; version=0.0.4")
    end
  end

  struct RootRedirectEndpoint
    include Azu::Endpoint(Azu::Request, JsonResponse)

    get "/"
    public!
    summary "Redirect root to UI console"
    success_status 302

    def initialize(@target : String)
    end

    def call : JsonResponse
      JsonResponse.new("", status: 302, content_type: "", headers: {"Location" => @target})
    end
  end
end
