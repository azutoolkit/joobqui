# Health Check Endpoint for Redis Monitoring
require "azu"

module JoobQUI
  # JSON response for health endpoints
  struct HealthJsonResponse
    include Azu::Response

    @data : String

    def initialize(data)
      @data = data.to_json
    end

    def render
      @data
    end
  end

  # Shared helper methods for health endpoints
  module HealthHelpers
    def measure_operation_time(&block)
      start_time = Time.monotonic
      yield
      (Time.monotonic - start_time).total_milliseconds
    end
  end

  class Health::Redis
    include Azu::Endpoint(Request, Azu::Response)
    include HealthHelpers
    get "/health/redis"

    def call : Azu::Response
      begin
        redis_store = JoobQ.store.as(JoobQ::RedisStore)

        # Basic health check
        health_check = redis_store.health_check

        # Determine overall status
        overall_status = health_check["status"].as(String)

        response_data = {
          "status"       => overall_status,
          "timestamp"    => Time.local.to_rfc3339,
          "redis_health" => health_check,
        }

        HealthJsonResponse.new(response_data)
      rescue ex
        HealthJsonResponse.new({
          "status"    => "unhealthy",
          "error"     => ex.message,
          "timestamp" => Time.local.to_rfc3339,
        })
      end
    end
  end

  class Health::RedisPool
    include Azu::Endpoint(Request, Azu::Response)
    get "/health/redis/pool"

    def call : Azu::Response
      begin
        pool_health = RedisConnectionService.health_check
        HealthJsonResponse.new(pool_health)
      rescue ex
        HealthJsonResponse.new({
          "status"    => "unhealthy",
          "error"     => ex.message,
          "timestamp" => Time.local.to_rfc3339,
        })
      end
    end
  end

  class Health::RedisDetailed
    include Azu::Endpoint(Request, Azu::Response)
    include HealthHelpers
    get "/health/redis/detailed"

    def call : Azu::Response
      begin
        redis_store = JoobQ.store.as(JoobQ::RedisStore)

        # Comprehensive health check
        start_time = Time.monotonic

        # Multiple operations to test different aspects with optimized connections
        ping_time = measure_operation_time do
          RedisConnectionService.with_optimized_connection("health_ping") do
            redis_store.redis.ping
          end
        end
        queue_size_time = measure_operation_time do
          RedisConnectionService.with_optimized_connection("health_queue_size") do
            redis_store.queue_size("email")
          end
        end

        total_time = (Time.monotonic - start_time).total_milliseconds

        health_check = redis_store.health_check

        detailed_response = {
          "status"              => "healthy",
          "timestamp"           => Time.local.to_rfc3339,
          "performance_metrics" => {
            "total_check_time_ms" => total_time.round(2),
            "ping_time_ms"        => ping_time.round(2),
            "queue_size_time_ms"  => queue_size_time.round(2),
          },
          "redis_health" => health_check,
        }

        HealthJsonResponse.new(detailed_response)
      rescue ex
        HealthJsonResponse.new({
          "status"          => "unhealthy",
          "error"           => ex.message,
          "timestamp"       => Time.local.to_rfc3339,
          "recommendations" => ["Check Redis server status", "Verify network connectivity"],
        })
      end
    end
  end
end
