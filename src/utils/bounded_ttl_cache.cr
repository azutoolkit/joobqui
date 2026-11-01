require "sync/mutex"

module JoobQUI
  # Thread-safe, bounded in-memory cache with fixed TTL expiry.
  # Used by hot-path standing and MFA checks so each active account costs at most
  # one database query per TTL window while bounding memory under flood conditions.
  class BoundedTtlCache(K, V)
    private record Entry(V), value : V, at : Time::Instant

    def initialize(@ttl : Time::Span = 30.seconds, @max : Int32 = 5_000)
      @entries = {} of K => Entry(V)
      @lock = Sync::Mutex.new
    end

    def get?(key : K) : V?
      @lock.synchronize do
        entry = @entries[key]?
        entry.value if entry && Time.instant - entry.at < @ttl
      end
    end

    def set(key : K, value : V) : V
      @lock.synchronize do
        @entries.clear if @entries.size >= @max
        @entries[key] = Entry(V).new(value, Time.instant)
      end
      value
    end

    def forget(key : K) : Nil
      @lock.synchronize { @entries.delete(key) }
    end

    def clear : Nil
      @lock.synchronize { @entries.clear }
    end
  end
end
