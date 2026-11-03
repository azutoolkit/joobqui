require "../../services/operations/grant"
require "../../requests/no_input"
require "../../responses/json"

module JoobQUI::Operations::Endpoints
  alias RedisSource = -> ::Redis::PooledClient

  # `GET /internal/telemetry`: the counters of this agent's queues, for the fleet. Reached only with a grant for exactly
  # this call (`Operations::Gate`).
  struct TelemetryEndpoint
    alias Body = Hash(String, Int64)

    include Azu::Endpoint(Api::NoInput, Api::Json(Body))

    get "/internal/telemetry"

    def initialize(@redis : RedisSource)
    end

    def call : Api::Json(Body)
      redis = @redis.call
      Api::Json(Body).new({
        "processed_total" => redis.hget("joobq:stats:total_processed", "global").try(&.to_i64) || 0_i64,
        "completed_total" => redis.hget("joobq:stats:total_completed", "global").try(&.to_i64) || 0_i64,
        "retries_total"   => redis.hget("joobq:stats:total_retries", "global").try(&.to_i64) || 0_i64,
        "delayed"         => redis.zcard("joobq:delayed_jobs").to_i64,
        "dead"            => redis.zcard("joobq:dead_letter").to_i64,
      })
    end
  end

  # `GET /api/v1/license`: an agent has no licence of its own; it says that sign-in is shared.
  struct LicenseEndpoint
    alias Body = NamedTuple(shared_login: Bool, configured: Bool)

    include Azu::Endpoint(Api::NoInput, Api::Json(Body))

    get "/api/v1/license"

    def initialize(@body : Body)
    end

    def call : Api::Json(Body)
      Api::Json(Body).new(@body)
    end
  end

  # The gate's own small Azu app, as `Licensing::Endpoints.router`: the API's router sits behind the gate.
  def self.router(redis : RedisSource) : {Azu::Router, HTTP::Handler}
    config = Azu::Configuration.new
    config.router.head_wrapping = false
    config.router.method_override = false
    router = config.router
    router.endpoint(TelemetryEndpoint.new(redis))
    router.endpoint(LicenseEndpoint.new({shared_login: true, configured: true}))
    {router, Azu::App.new(config).dispatcher}
  end
end
