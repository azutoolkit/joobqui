require "./redis_transport"
require "./bounded_json"
require "./schema_registry"
require "./secret_box"
require "./redis_runtime"

module JoobQUI::ControlPlane
  class RedisStore < EngineStore
    ADMIT = <<-LUA
      local prior = redis.call('GET', KEYS[2])
      if prior then
        if prior ~= ARGV[1] then return redis.error_reply('admission conflict') end
        return ARGV[2]
      end
      local kind = redis.call('TYPE', KEYS[1]).ok
      if kind ~= 'none' and kind ~= 'list' then return redis.error_reply('invalid queue') end
      redis.call('SET', KEYS[2], ARGV[1], 'EX', 172800)
      local admitted = redis.pcall('RPUSH', KEYS[1], ARGV[3])
      if type(admitted) == 'table' and admitted.err then
        redis.call('DEL', KEYS[2])
        return redis.error_reply('admission refused')
      end
      return ARGV[2]
      LUA

    @connection : RedisConnection?

    def initialize(@pool : RedisPool); end

    private def command(arguments : Array(String)) : String?
      conn = @connection ||= @pool.checkout
      conn.command(arguments)
    rescue
      @connection.try { |c| @pool.release(c, broken: true) }
      @connection = nil
      raise ApiFailure.new(503, "redis_outcome_unavailable")
    end

    def telemetry : JSON::Any
      # Fixed JoobQ SDK metric keys; no KEYS, scans, customer classes or writes.
      finished = ::Channel(Nil).new(1)
      expired = false
      spawn do
        select
        when finished.receive
        when timeout(12.seconds)
          expired = true
          @connection.try(&.close)
        end
      end
      begin
        values = {} of String => JSON::Any
        {"processed_total" => "joobq:stats:total_processed", "completed_total" => "joobq:stats:total_completed", "retries_total" => "joobq:stats:total_retries"}.each do |name, key|
          value = command(["HGET", key, "global"])
          values[name] = JSON::Any.new(value ? value.to_i64 : 0_i64)
        end
        values["delayed"] = JSON::Any.new(command(["ZCARD", "joobq:delayed_jobs"]).not_nil!.to_i64)
        values["dead"] = JSON::Any.new(command(["ZCARD", "joobq:dead_letter"]).not_nil!.to_i64)
        raise ApiFailure.new(503, "telemetry_deadline_exceeded") if expired
        raise ApiFailure.new(503, "telemetry_values_unavailable") unless values.values.all? { |value| (0_i64..9007199254740991_i64).includes?(value.as_i64) }
        JSON::Any.new(values)
      ensure
        finished.send(nil)
      end
    end

    def registry(job_type : String) : PublishedJob?
      text = command(["GET", "joobqui:registry:v1:#{job_type}"]) || return nil
      raise ApiFailure.new(422, "schema_too_complex") if BoundedJSON.depth(text) > 32
      body = JSON.parse(text)
      raise ApiFailure.new(422, "unsupported_registry") unless body["version"].as_i == 1
      retries, ttl = body["retries"].as_i, body["ttl_ms"].as_i64
      queue = body["queue"].as_s
      raise ApiFailure.new(422, "unsupported_registry") unless /\A[A-Za-z0-9_.:-]{1,100}\z/.matches?(queue) && (0..1000).includes?(retries) && (1_i64..604800000_i64).includes?(ttl)
      PublishedJob.new(queue, body["schema"], retries, ttl)
    rescue ex : ApiFailure
      raise ex
    rescue
      raise ApiFailure.new(422, "unsupported_registry")
    end

    def receipt(id : UUID, fingerprint : String) : String?
      prior = command(["GET", "joobqui:admission:v1:#{id}"]) || return nil
      raise ApiFailure.new(409, "admission_conflict") unless prior == "#{fingerprint}:#{id}"
      id.to_s
    end

    def admit(id : UUID, fingerprint : String, queue : String, wire : String) : String
      command(["EVAL", ADMIT, "2", queue, "joobqui:admission:v1:#{id}", "#{fingerprint}:#{id}", id.to_s, wire]) || raise ApiFailure.new(503, "redis_outcome_unavailable")
    end

    def close : Nil
      @connection.try { |c| @pool.release(c) }
      @connection = nil
    end
  end

  class RedisPool
    @idle = [] of RedisConnection
    @lock = Mutex.new
    @slots : ::Channel(Nil)
    @closed = false
    @waiting = 0
    @touched : Time::Instant = Time.instant

    def touched : Time::Instant
      @lock.synchronize { @touched }
    end

    def initialize(@endpoint : RedisEndpoint, @connector : RedisConnector, @global : ::Channel(Nil), @limits : RedisLimits = RedisLimits.new, @telemetry : RedisTelemetry = RedisTelemetry.new)
      @slots = ::Channel(Nil).new(@limits.per_environment)
      @limits.per_environment.times { @slots.send(nil) }
    end

    def checkout : RedisConnection
      @lock.synchronize do
        raise ApiFailure.new(503, "redis_pool_unavailable") if @closed || @waiting >= @limits.waiters
        @waiting += 1
        @touched = Time.instant
      end
      acquired = false
      begin
        select
        when @slots.receive
          acquired = true
        when timeout(@limits.checkout)
          @telemetry.pressure
          raise ApiFailure.new(503, "redis_pool_exhausted")
        end
        connection = @lock.synchronize do
          raise ApiFailure.new(503, "redis_pool_unavailable") if @closed
          @idle.pop?
        end
        return connection if connection
        select
        when @global.receive
        else
          @telemetry.pressure
          raise ApiFailure.new(503, "redis_connection_budget_exhausted")
        end
        begin
          @connector.connect(@endpoint).tap { @telemetry.connection(1) }
        rescue ex
          @global.send(nil)
          raise ex
        end
      rescue ex
        @slots.send(nil) if acquired
        raise ex
      ensure
        @lock.synchronize { @waiting -= 1 }
      end
    end

    def release(connection : RedisConnection, broken : Bool = false) : Nil
      destroy = @lock.synchronize do
        if @closed || broken
          true
        else
          @idle << connection
          @touched = Time.instant
          false
        end
      end
      if destroy
        connection.close
        @global.send(nil)
        @telemetry.connection(-1)
      end
      @slots.send(nil)
    end

    def close : Nil
      idle = @lock.synchronize do
        @closed = true
        items = @idle.dup
        @idle.clear
        items
      end
      idle.each { |c| c.close; @global.send(nil); @telemetry.connection(-1) }
    end
  end

  class RedisStoreLease < StoreLease
    getter store : RedisStore

    def initialize(pool : RedisPool)
      @store = RedisStore.new(pool)
    end

    def close : Nil
      @store.close
    end
  end

  class RedisStoreProvider < StoreProvider
    getter telemetry : RedisTelemetry
    getter limits : RedisLimits
    @pools = {} of String => RedisPool
    @lock = Mutex.new
    @global : ::Channel(Nil)

    def initialize(@box : SecretBox, @connector : RedisConnector = TLSRedisConnector.new, @limits : RedisLimits = RedisLimits.new, @telemetry : RedisTelemetry = RedisTelemetry.new)
      @global = ::Channel(Nil).new(@limits.total)
      @limits.total.times { @global.send(nil) }
    end

    def acquire(environment : JoobQPro::Tenancy::Environment) : StoreLease
      prefix = "#{environment.organization_id}:#{environment.id}:"
      key = prefix + environment.credential_revision.to_s
      pool = @lock.synchronize do
        @pools.keys.each do |known|
          item = @pools[known]
          if known.starts_with?(prefix) && known.split(':').last.to_i64 > environment.credential_revision
            raise ApiFailure.new(503, "environment_revision_changed")
          end
          if (known.starts_with?(prefix) && known != key) || Time.instant - item.touched > @limits.idle
            @pools.delete(known)
            item.close
          end
        end
        unless @pools.has_key?(key)
          if @pools.size >= @limits.cached_pools
            oldest = @pools.min_by { |_, p| p.touched }.first
            @pools.delete(oldest).try(&.close)
          end
          scope = JoobQPro::Tenancy::Scope.new(environment.organization_id, environment.id)
          @pools[key] = RedisPool.new(RedisEndpoint.new(@box.open(environment.sealed_credentials, scope)), @connector, @global, @limits, @telemetry)
        end
        @pools[key]
      end
      RedisStoreLease.new(pool)
    rescue ex : ApiFailure
      raise ex
    rescue
      raise ApiFailure.new(503, "environment_credentials_unavailable")
    end

    # Shares the instance budget with all environment pools. No failed probe URL
    # is cached or persisted, and every connect repeats destination authorization.
    def with_connection(endpoint : RedisEndpoint, &block : RedisConnection -> Nil) : Nil
      select
      when @global.receive
      else
        @telemetry.pressure
        raise ApiFailure.new(503, "redis_connection_budget_exhausted")
      end
      connection = nil
      begin
        connection = @connector.connect(endpoint)
        @telemetry.connection(1)
        yield connection
      ensure
        if connection
          connection.close
          @telemetry.connection(-1)
        end
        @global.send(nil)
      end
    end

    def sweep : Nil
      @lock.synchronize do
        @pools.keys.each do |key|
          if Time.instant - @pools[key].touched > @limits.idle
            @pools.delete(key).try(&.close)
          end
        end
      end
    end

    def retire(environment : JoobQPro::Tenancy::Environment) : Nil
      acquire(environment).close
    end

    def close : Nil
      @lock.synchronize { @pools.each_value(&.close); @pools.clear }
    end
  end

  class PooledProbeConnections < ProbeConnections
    def initialize(@provider : RedisStoreProvider); end

    def with_connection(endpoint : RedisEndpoint, &block : RedisConnection -> Nil) : Nil
      @provider.with_connection(endpoint) { |connection| yield connection }
    end
  end
end
