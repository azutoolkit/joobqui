module JoobQUI::Api
  # Slows password guessing: after `limit` failures from one client for one user within `window`, that pair
  # is refused until the oldest failure ages out. A success clears it. Kept in memory (per process).
  class LoginThrottle
    MAX_KEYS = 10_000

    def initialize(@limit : Int32 = 5, @window : Time::Span = 5.minutes, @clock : -> Time::Instant = -> { Time.instant })
      @failures = {} of String => Array(Time::Instant)
      @lock = Sync::Mutex.new
    end

    # Seconds until another attempt is allowed, or nil when one is allowed now.
    def retry_after(key : String) : Int32?
      @lock.synchronize do
        recent = recent(key)
        return if recent.size < @limit

        (@window - (@clock.call - recent.first)).total_seconds.ceil.to_i.clamp(1, Int32::MAX)
      end
    end

    def failed(key : String) : Nil
      @lock.synchronize do
        @failures.shift if @failures.size >= MAX_KEYS && !@failures.has_key?(key)
        (@failures[key] ||= [] of Time::Instant) << @clock.call
      end
    end

    def succeeded(key : String) : Nil
      @lock.synchronize { @failures.delete(key) }
    end

    private def recent(key : String) : Array(Time::Instant)
      list = @failures[key]? || return [] of Time::Instant
      list.reject! { |at| @clock.call - at >= @window }
      @failures.delete(key) if list.empty?
      list
    end
  end
end
