require "./job_ports"

module JoobQUI::ControlPlane
  class RedisLimits
    getter per_environment : Int32
    getter total : Int32
    getter cached_pools : Int32
    getter waiters : Int32
    getter polling : Int32
    getter checkout : Time::Span
    getter idle : Time::Span

    def initialize(env = ENV)
      @per_environment = number(env, "JOOBQUI_REDIS_PER_ENVIRONMENT", 4, 1..32)
      @total = number(env, "JOOBQUI_REDIS_TOTAL", 128, 4..2048)
      @cached_pools = number(env, "JOOBQUI_REDIS_CACHED_POOLS", 32, 1..512)
      @waiters = number(env, "JOOBQUI_REDIS_WAITERS", 8, 1..64)
      @polling = number(env, "JOOBQUI_POLL_CONCURRENCY", 8, 1..8)
      @checkout = number(env, "JOOBQUI_REDIS_CHECKOUT_MS", 1000, 100..1000).milliseconds
      @idle = number(env, "JOOBQUI_REDIS_IDLE_SECONDS", 300, 1..300).seconds
      raise ArgumentError.new("Redis environment budget exceeds total budget") if @per_environment > @total
    end

    private def number(env, name, default, range)
      value = (env[name]? || default.to_s).to_i?
      raise ArgumentError.new("Invalid #{name}") unless value && range.includes?(value)
      value
    end
  end

  # Fixed metric names, no credential, URL, or unbounded tenant labels.
  abstract class MetricsSource
    abstract def render : String
  end

  class RedisTelemetry < MetricsSource
    @lock = Mutex.new
    @connections = 0
    @probes = 0_i64
    @failures = 0_i64
    @pressure = 0_i64
    @observations = {} of String => Int64

    def connection(delta : Int32) : Nil
      @lock.synchronize { @connections += delta }
    end

    def pressure : Nil
      @lock.synchronize { @pressure += 1 }
    end

    def probe(level : String?) : Nil
      @lock.synchronize do
        @probes += 1
        if level
          @observations[level] = (@observations[level]? || 0_i64) + 1
        else
          @failures += 1
        end
      end
    end

    def render : String
      @lock.synchronize do
        String.build do |io|
          io << "# TYPE joobqui_redis_connections gauge\njoobqui_redis_connections #{@connections}\n"
          io << "# TYPE joobqui_redis_pool_pressure_total counter\njoobqui_redis_pool_pressure_total #{@pressure}\n"
          io << "# TYPE joobqui_redis_probes_total counter\njoobqui_redis_probes_total #{@probes}\n"
          io << "# TYPE joobqui_redis_probe_failures_total counter\njoobqui_redis_probe_failures_total #{@failures}\n"
          io << "# TYPE joobqui_redis_durability_observations_total counter\n"
          %w[Durable Weak None Unverified].each { |level| io << "joobqui_redis_durability_observations_total{level=\"#{level}\"} #{@observations[level]? || 0}\n" }
        end
      end
    end
  end

  abstract class ProbeConnections
    abstract def with_connection(endpoint : RedisEndpoint, &block : RedisConnection -> Nil) : Nil
  end
end
