module JoobQ
  class MetricsCollector
    @process_id : Int64

    def initialize(@metrics : Hash(String, Metrics), @instance_id : String = System.hostname, )
      @redis = RedisStore.instance.redis
      @process_id = Process.pid
      @overtime_series = OvertimeSeries.new
    end

    # Start metrics collection process
    def start_metrics_collection
      spawn do
        loop do
          collect_and_store_metrics
          sleep 5.seconds
        end
      end
      Log.info { "Metrics collection started..." }
    end

    # Collect and store per-queue metrics into Redis
    def collect_and_store_metrics
      @metrics.each do |queue_name, queue_metrics|
        metrics_key = "joobq:metrics:#{@instance_id}:#{@process_id}:#{queue_name}"
        @redis.hmset metrics_key, collect_queue_metrics(queue_metrics)
      end
    end

    # Collect metrics for a single queue
    def collect_queue_metrics(queue_metrics)
      metrics = queue_metrics.metrics.to_h
      metrics[:instance_id] = @instance_id
      metrics[:process_id] = @process_id
      metrics[:last_updated] = Time.local.to_unix
      metrics
    end
  end
end
