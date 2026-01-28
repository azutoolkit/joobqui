module JoobQUI
  # Redis Connection Pool Management Service
  # Provides centralized Redis connection pool configuration and monitoring
  class RedisConnectionService
    # Optimized Redis connection pool settings
    OPTIMAL_POOL_SIZE        = ENV.fetch("REDIS_POOL_SIZE", "500").to_i
    OPTIMAL_POOL_TIMEOUT     = ENV.fetch("REDIS_POOL_TIMEOUT", "2.0").to_f64
    OPTIMAL_CHECKOUT_TIMEOUT = ENV.fetch("REDIS_CHECKOUT_TIMEOUT", "1.0").to_f64
    OPTIMAL_MAX_RETRIES      = ENV.fetch("REDIS_MAX_RETRIES", "3").to_i

    # Thread-safe counters using Atomic operations
    @@total_requests = Atomic(Int64).new(0_i64)
    @@failed_requests = Atomic(Int64).new(0_i64)
    @@pool_exhaustions = Atomic(Int64).new(0_i64)

    # Mutex-protected state for non-atomic operations
    @@stats_mutex = Mutex.new
    @@avg_response_time : Float64 = 0.0
    @@last_error : String? = nil

    # Get optimized Redis store configuration
    def self.optimized_redis_store : JoobQ::RedisStore
      # Create Redis store with optimized settings
      JoobQ::RedisStore.new(
        host: ENV.fetch("REDIS_HOST", "localhost"),
        port: ENV.fetch("REDIS_PORT", "6379").to_i,
        password: ENV["REDIS_PASS"]?,
        pool_size: OPTIMAL_POOL_SIZE,
        pool_timeout: OPTIMAL_POOL_TIMEOUT
      )
    end

    # Execute Redis operation with connection pool optimization
    def self.with_optimized_connection(operation_name : String, &block)
      start_time = Time.monotonic
      @@total_requests.add(1) # Atomic increment

      begin
        # Use connection with timeout and retry logic
        result = with_connection_retry(operation_name, &block)

        # Update success metrics
        response_time = (Time.monotonic - start_time).total_milliseconds
        update_avg_response_time(response_time)

        result
      rescue ex : Redis::PoolTimeoutError
        @@pool_exhaustions.add(1) # Atomic increment
        @@failed_requests.add(1)  # Atomic increment
        set_last_error(ex.message)

        Log.error &.emit("Redis connection pool exhausted",
          operation: operation_name,
          pool_size: OPTIMAL_POOL_SIZE,
          pool_timeout: OPTIMAL_POOL_TIMEOUT,
          total_requests: @@total_requests.get,
          pool_exhaustions: @@pool_exhaustions.get
        )

        # Return fallback response instead of crashing
        handle_pool_exhaustion_fallback(operation_name, ex)
      rescue ex
        @@failed_requests.add(1) # Atomic increment
        set_last_error(ex.message)

        Log.error &.emit("Redis operation failed",
          operation: operation_name,
          error: ex.message
        )

        raise ex
      end
    end

    # Get connection pool statistics (thread-safe)
    def self.connection_stats : Hash(String, JSON::Any)
      avg_time, last_err = @@stats_mutex.synchronize do
        {@@avg_response_time, @@last_error}
      end

      {
        "pool_size"            => JSON::Any.new(OPTIMAL_POOL_SIZE),
        "pool_timeout"         => JSON::Any.new(OPTIMAL_POOL_TIMEOUT),
        "checkout_timeout"     => JSON::Any.new(OPTIMAL_CHECKOUT_TIMEOUT),
        "max_retries"          => JSON::Any.new(OPTIMAL_MAX_RETRIES),
        "total_requests"       => JSON::Any.new(@@total_requests.get),
        "failed_requests"      => JSON::Any.new(@@failed_requests.get),
        "pool_exhaustions"     => JSON::Any.new(@@pool_exhaustions.get),
        "success_rate"         => JSON::Any.new(calculate_success_rate),
        "avg_response_time_ms" => JSON::Any.new(avg_time),
        "last_error"           => JSON::Any.new(last_err),
      }
    end

    # Health check for Redis connection pool
    def self.health_check : Hash(String, JSON::Any)
      begin
        redis_store = JoobQ.store.as(JoobQ::RedisStore)

        # Test basic connectivity
        start_time = Time.monotonic
        redis_store.redis.ping
        response_time = (Time.monotonic - start_time).total_milliseconds

        {
          "status"           => JSON::Any.new("healthy"),
          "response_time_ms" => JSON::Any.new(response_time.round(2)),
          "connection_stats" => JSON::Any.new(connection_stats),
          "pool_health"      => JSON::Any.new("optimal"),
        }
      rescue ex
        {
          "status"           => JSON::Any.new("unhealthy"),
          "error"            => JSON::Any.new(ex.message || "Unknown error"),
          "connection_stats" => JSON::Any.new(connection_stats),
          "pool_health"      => JSON::Any.new("degraded"),
        }
      end
    end

    private def self.with_connection_retry(operation_name : String, &block)
      attempt = 0
      base_delay = 0.1

      loop do
        begin
          return yield
        rescue ex : Redis::PoolTimeoutError
          attempt += 1

          if attempt >= OPTIMAL_MAX_RETRIES
            raise ex
          end

          # Exponential backoff with jitter
          delay = base_delay * (2 ** (attempt - 1)) + rand * 0.05
          Log.warn &.emit("Redis connection retry",
            operation: operation_name,
            attempt: attempt,
            max_retries: OPTIMAL_MAX_RETRIES,
            delay_seconds: delay.round(3)
          )

          sleep(delay.seconds)
        rescue ex
          # Non-pool related errors should not be retried
          raise ex
        end
      end
    end

    private def self.handle_pool_exhaustion_fallback(operation_name : String, ex : Exception)
      case operation_name
      when "queue_size"
        # Return cached queue sizes or default values
        Log.warn &.emit("Using fallback for queue_size operation")
        return 0_i64
      when "health_check"
        return {"status" => "degraded", "error" => "Connection pool exhausted"}
      else
        # For other operations, re-raise with more context
        raise Redis::PoolTimeoutError.new("Connection pool exhausted for #{operation_name}: #{ex.message}")
      end
    end

    # Thread-safe update of average response time
    private def self.update_avg_response_time(new_time : Float64)
      @@stats_mutex.synchronize do
        # Exponential moving average
        alpha = 0.1
        @@avg_response_time = (alpha * new_time) + ((1 - alpha) * @@avg_response_time)
      end
    end

    # Thread-safe setter for last error
    private def self.set_last_error(message : String?)
      @@stats_mutex.synchronize do
        @@last_error = message
      end
    end

    # Calculate success rate using atomic counters
    private def self.calculate_success_rate : Float64
      total = @@total_requests.get
      failed = @@failed_requests.get

      return 100.0 if total == 0
      return 0.0 if total == failed

      ((total - failed).to_f / total.to_f) * 100.0
    end
  end
end
