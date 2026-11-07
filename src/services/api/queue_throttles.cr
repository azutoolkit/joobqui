module JoobQUI::Api
  # Throttles an operator sets on a queue from the console or the API (`PUT /api/v1/queues/:name/throttle`): at most
  # `limit` claims per `period_ms`, cluster-wide. They exist for queues the JoobQ configuration does not define, which
  # are the queues only SDK workers serve; a configured queue keeps the throttle its configuration gives it. The SDK
  # gateway applies them when it hands out tasks; Crystal workers read only their configuration.
  class QueueThrottles
    KEY            = "joobqui:queue_throttles"
    LIMITS         = 1..100_000
    PERIODS_MS     = 1_000_i64..86_400_000_i64
    CONFIG_SOURCE  = "config"
    CONSOLE_SOURCE = "console"
    # The gateway's per-queue throttle slot (`Resources::SdkGateway::THROTTLE_PREFIX`).
    SLOT_PREFIX = "joobqui:sdk:throttle:"

    def initialize(@redis : ::Redis::PooledClient)
    end

    def get(queue : String) : Views::Throttle?
      raw = @redis.hget(KEY, queue) || return
      stored = JSON.parse(raw)
      Views::Throttle.new(stored["limit"].as_i, stored["period_ms"].as_i64, CONSOLE_SOURCE)
    rescue JSON::ParseException | KeyError | TypeCastError
      nil
    end

    # Setting or removing one also drops the queue's current throttle slot (`SLOT_PREFIX`), so a new rate applies on
    # the next claim instead of after the old interval.
    def set(queue : String, limit : Int32, period_ms : Int64) : Views::Throttle
      @redis.hset(KEY, queue, {limit: limit, period_ms: period_ms}.to_json)
      @redis.del(SLOT_PREFIX + queue)
      Views::Throttle.new(limit, period_ms, CONSOLE_SOURCE)
    end

    # True when there was one to remove.
    def delete(queue : String) : Bool
      removed = @redis.hdel(KEY, queue) > 0
      @redis.del(SLOT_PREFIX + queue)
      removed
    end
  end
end
