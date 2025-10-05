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
    def calculate_uptime_percentage(health_check : Hash, circuit_stats : Hash) : Float64
      # Simplified calculation - in practice you'd track this over time
      if health_check["status"] == "healthy" && circuit_stats["circuit_open"] == false
        99.99
      elsif circuit_stats["circuit_open"] == true
        95.0  # Assume some degradation when circuit is open
      else
        98.0  # Partial degradation
      end
    end

    def determine_overall_status(health_check : Hash, circuit_stats : Hash, uptime_percentage : Float64) : String
      if health_check["status"] == "healthy" && circuit_stats["circuit_open"] == false && uptime_percentage >= 99.9
        "healthy"
      elsif uptime_percentage >= 95.0
        "degraded"
      else
        "unhealthy"
      end
    end

    def generate_recommendations(health_check : Hash, circuit_stats : Hash, uptime_percentage : Float64) : Array(String)
      recommendations = [] of String

      if circuit_stats["circuit_open"] == true
        recommendations << "Circuit breaker is open - check Redis server status"
        recommendations << "Consider resetting circuit breaker if Redis is healthy"
      end

      if uptime_percentage < 99.9
        recommendations << "Uptime below 99.9% - review Redis configuration"
      end

      response_time_value = health_check["response_time_ms"]?
      if response_time_value && response_time_value.is_a?(Float64) && response_time_value > 50
        recommendations << "Redis response time is high - check server performance"
      end

      if recommendations.empty?
        recommendations << "Redis is performing optimally"
      end

      recommendations
    end

    def generate_detailed_recommendations(health_check : Hash, circuit_stats : Hash, total_time : Float64) : Array(String)
      recommendations = generate_recommendations(health_check, circuit_stats, 99.99)

      if total_time > 100
        recommendations << "Overall health check time is high - consider optimizing operations"
      end

      recommendations
    end

    def generate_circuit_breaker_actions(circuit_stats : Hash) : Array(String)
      actions = [] of String

      if circuit_stats["circuit_open"] == true
        actions << "Reset circuit breaker if Redis server is healthy"
        actions << "Check Redis server logs for connection issues"
        actions << "Verify network connectivity to Redis"
      else
        actions << "Circuit breaker is functioning normally"
        actions << "Monitor for any performance degradation"
      end

      actions
    end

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
        circuit_stats = redis_store.circuit_breaker_stats

        # Calculate uptime percentage
        uptime_percentage = calculate_uptime_percentage(health_check, circuit_stats)

        # Determine overall status
        overall_status = determine_overall_status(health_check, circuit_stats, uptime_percentage)

        response_data = {
          "status" => overall_status,
          "uptime_percentage" => uptime_percentage.round(4),
          "timestamp" => Time.local.to_rfc3339,
          "redis_health" => health_check,
          "circuit_breaker" => circuit_stats,
          "recommendations" => generate_recommendations(health_check, circuit_stats, uptime_percentage)
        }

        HealthJsonResponse.new(response_data)

      rescue ex
        HealthJsonResponse.new({
          "status" => "unhealthy",
          "error" => ex.message,
          "timestamp" => Time.local.to_rfc3339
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

        # Multiple operations to test different aspects
        ping_time = measure_operation_time { redis_store.redis.ping }
        queue_size_time = measure_operation_time { redis_store.queue_size("email") }

        total_time = (Time.monotonic - start_time).total_milliseconds

        health_check = redis_store.health_check
        circuit_stats = redis_store.circuit_breaker_stats

        detailed_response = {
          "status" => "healthy",
          "timestamp" => Time.local.to_rfc3339,
          "performance_metrics" => {
            "total_check_time_ms" => total_time.round(2),
            "ping_time_ms" => ping_time.round(2),
            "queue_size_time_ms" => queue_size_time.round(2)
          },
          "redis_health" => health_check,
          "circuit_breaker" => circuit_stats,
          "recommendations" => generate_detailed_recommendations(health_check, circuit_stats, total_time)
        }

        HealthJsonResponse.new(detailed_response)

      rescue ex
        HealthJsonResponse.new({
          "status" => "unhealthy",
          "error" => ex.message,
          "timestamp" => Time.local.to_rfc3339,
          "recommendations" => ["Check Redis server status", "Verify network connectivity", "Review circuit breaker logs"]
        })
      end
    end
  end

  class Health::CircuitBreaker
    include Azu::Endpoint(Request, Azu::Response)
    include HealthHelpers
    get "/health/redis/circuit-breaker"

    def call : Azu::Response
      begin
        redis_store = JoobQ.store.as(JoobQ::RedisStore)
        circuit_stats = redis_store.circuit_breaker_stats

        # Provide circuit breaker specific information
        response_data = {
          "circuit_breaker" => circuit_stats,
          "timestamp" => Time.local.to_rfc3339,
          "status" => circuit_stats["circuit_open"] == true ? "open" : "closed",
          "actions" => generate_circuit_breaker_actions(circuit_stats)
        }

        HealthJsonResponse.new(response_data)

      rescue ex
        HealthJsonResponse.new({
          "error" => ex.message,
          "timestamp" => Time.local.to_rfc3339
        })
      end
    end
  end

  class Health::ResetCircuitBreaker
    include Azu::Endpoint(Request, Azu::Response)
    include HealthHelpers
    post "/health/redis/reset-circuit-breaker"

    def call : Azu::Response
      begin
        redis_store = JoobQ.store.as(JoobQ::RedisStore)
        redis_store.reset_circuit_breaker

        response_data = {
          "message" => "Circuit breaker reset successfully",
          "timestamp" => Time.local.to_rfc3339,
          "new_status" => redis_store.circuit_breaker_stats
        }

        HealthJsonResponse.new(response_data)

      rescue ex
        HealthJsonResponse.new({
          "error" => ex.message,
          "timestamp" => Time.local.to_rfc3339
        })
      end
    end
  end
end
