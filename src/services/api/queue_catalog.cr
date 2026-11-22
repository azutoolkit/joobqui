module JoobQUI::Api
  record QueueConfig, workers : Int32, throttle : Views::Throttle?

  # Which queues exist and how they were configured. The console only manages known queues.
  abstract class QueueCatalog
    abstract def names : Array(String)
    abstract def config(name : String) : QueueConfig?

    def includes?(name : String) : Bool
      names.includes?(name)
    end
  end

  # Queues from the JoobQ configuration (`config/joobq.*.yml`).
  class ConfiguredQueues < QueueCatalog
    def names : Array(String)
      JoobQ.config.queues.keys
    end

    def config(name : String) : QueueConfig?
      queue = JoobQ.config.queues[name]? || return
      throttle = queue.throttle_limit.try { |t| Views::Throttle.new(t[:limit], t[:period].total_milliseconds.to_i64, QueueThrottles::CONFIG_SOURCE) }
      QueueConfig.new(queue.total_workers, throttle)
    end
  end

  # A fixed set of queues (tests, tools).
  class StaticQueues < QueueCatalog
    def initialize(@workers : Hash(String, Int32))
    end

    def names : Array(String)
      @workers.keys
    end

    def config(name : String) : QueueConfig?
      @workers[name]?.try { |workers| QueueConfig.new(workers, nil) }
    end
  end

  # Queues from `inner` plus every queue Redis knows about: ones with processed-job counters and ones
  # live workers say they serve. The console process often does not load the queue configuration,
  # and workers elsewhere may serve queues it has never heard of.
  class ObservedQueues < QueueCatalog
    STATS = JoobQ::Keys.stat("processed")

    def initialize(@inner : QueueCatalog, @redis : ::Redis::PooledClient, @workers : -> Array(JoobQ::WorkerInfo))
    end

    def names : Array(String)
      counted = @redis.hkeys(STATS).map(&.to_s)
      served = @workers.call.flat_map(&.queues)
      (@inner.names + counted + served).uniq.sort
    end

    def config(name : String) : QueueConfig?
      @inner.config(name)
    end
  end
end
