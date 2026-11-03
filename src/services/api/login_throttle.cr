require "digest/sha256"
require "random/secure"

module JoobQUI::Api
  # Slows password guessing: after `limit` failures from one client for one user within `window`, that pair
  # is refused until the oldest failure ages out. A success clears it.
  #
  # With `redis` the failures live in Redis, so every instance behind a load balancer shares one count, and each
  # check-and-record is a single script (a burst of parallel requests cannot all slip through, and the server's clock
  # decides, not each instance's). When Redis cannot answer, the throttle falls back to a count kept in memory (per
  # process) and logs it: a throttle that fails closed would take sign-in down with Redis, which is worse than
  # counting per instance for a while. The script needs Redis 5 or newer (it reads the clock with TIME and then writes).
  class LoginThrottle
    MAX_KEYS = 10_000
    PREFIX   = "joobqui:throttle:"

    # One sorted set per key, scored by time in milliseconds, one member per failure. Mode `check` only looks,
    # `attempt` records unless the limit is reached, `fail` records (up to twice the limit). Answers 0 when the call
    # may go ahead, else the milliseconds until the oldest failure ages out.
    SCRIPT = <<-LUA
      local t = redis.call('TIME')
      local now = tonumber(t[1]) * 1000 + math.floor(tonumber(t[2]) / 1000)
      local limit, window, mode = tonumber(ARGV[1]), tonumber(ARGV[2]), ARGV[3]
      redis.call('ZREMRANGEBYSCORE', KEYS[1], '-inf', now - window)
      local count = redis.call('ZCARD', KEYS[1])
      if mode ~= 'fail' and count >= limit then
        local oldest = redis.call('ZRANGE', KEYS[1], 0, 0, 'WITHSCORES')
        local wait = window - (now - tonumber(oldest[2]))
        if wait < 1 then wait = 1 end
        return wait
      end
      if mode == 'check' or (mode == 'fail' and count >= limit * 2) then return 0 end
      redis.call('ZADD', KEYS[1], now, ARGV[4])
      redis.call('PEXPIRE', KEYS[1], window)
      return 0
      LUA

    LOG_EVERY = 30.seconds

    # The throttle every instance of the application shares, kept in the Redis JoobQ uses. `name` keeps one
    # throttle's counts apart from another's.
    def self.shared(name : String, limit : Int32, window : Time::Span) : LoginThrottle
      new(limit, window, redis: -> { JoobQ::RedisStore.instance.redis }, name: name)
    end

    getter rate_limit : JoobQPro::RateLimit

    def initialize(@limit : Int32 = 5, @window : Time::Span = 5.minutes, @clock : -> Time::Instant = -> { Time.instant },
                   @redis : (-> ::Redis::PooledClient)? = nil, @name : String = "default")
      @rate_limit = JoobQPro::RateLimit.new(count: @limit, period: @window, key_suffix: @name)
      @failures = {} of String => Array(Time::Instant)
      @lock = Sync::Mutex.new
      @last_logged = nil.as(Time::Instant?)
    end

    # Seconds until another attempt is allowed, or nil when one is allowed now.
    def retry_after(key : String) : Int32?
      remote(key, "check") { local_retry_after(key) }
    end

    # Records an attempt, or, when the client has used its attempts up, returns the seconds until it may try again and
    # records nothing. Checking and recording in one step keeps a burst of parallel requests from all slipping through.
    def attempt(key : String) : Int32?
      remote(key, "attempt") { local_attempt(key) }
    end

    def failed(key : String) : Nil
      remote(key, "fail") { local_failed(key) }
      nil
    end

    def succeeded(key : String) : Nil
      @lock.synchronize { @failures.delete(key) }
      guarded { |redis| redis.del(redis_key(key)) }
      nil
    end

    # Asks Redis (when there is one), and answers from memory when it cannot.
    private def remote(key : String, mode : String, & : -> Int32?) : Int32?
      source = @redis || return yield
      begin
        wait = source.call.eval(SCRIPT, [redis_key(key)], [@limit.to_s, window_ms.to_s, mode, Random::Secure.hex(8)]).as(Int64)
        wait > 0 ? (wait / 1000.0).ceil.to_i.clamp(1, Int32::MAX) : nil
      rescue ex
        unavailable(ex)
        yield
      end
    end

    private def guarded(& : ::Redis::PooledClient -> _) : Nil
      source = @redis || return
      yield source.call
    rescue ex
      unavailable(ex)
    end

    private def unavailable(error : Exception) : Nil
      now = @clock.call
      quiet = @lock.synchronize do
        last = @last_logged
        next true if last && now - last < LOG_EVERY

        @last_logged = now
        false
      end
      return if quiet

      Handler::Log.warn(exception: error) { "The #{@name} throttle could not reach Redis; counting in memory on this instance until it can" }
    end

    private def redis_key(key : String) : String
      "#{PREFIX}#{@name}:#{Digest::SHA256.hexdigest(key)}"
    end

    private def window_ms : Int64
      @window.total_milliseconds.to_i64
    end

    private def local_retry_after(key : String) : Int32?
      @lock.synchronize do
        recent = recent(key)
        return if recent.size < @limit

        wait(recent)
      end
    end

    private def local_attempt(key : String) : Int32?
      @lock.synchronize do
        recent = recent(key)
        return wait(recent) if recent.size >= @limit

        record(key)
        nil
      end
    end

    private def local_failed(key : String) : Int32?
      @lock.synchronize { record(key) }
      nil
    end

    private def wait(recent : Array(Time::Instant)) : Int32
      (@window - (@clock.call - recent.first)).total_seconds.ceil.to_i.clamp(1, Int32::MAX)
    end

    private def record(key : String) : Nil
      @failures.shift if @failures.size >= MAX_KEYS && !@failures.has_key?(key)
      (@failures[key] ||= [] of Time::Instant) << @clock.call
    end

    private def recent(key : String) : Array(Time::Instant)
      list = @failures[key]? || return [] of Time::Instant
      list.reject! { |at| @clock.call - at >= @window }
      @failures.delete(key) if list.empty?
      list
    end
  end
end
