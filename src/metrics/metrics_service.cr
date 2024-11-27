module JoobQ
  module StatsUtils
    def self.percent_of(value : Number, total : Number) : Float64
      if total.to_f == 0 || value.to_f <= 0
        0.0
      else
        percentage = (value.to_f / total.to_f * 100)
        percentage = 100.0 if percentage > 100.0 # Optional: Cap at 100%
        percentage.round(2)
      end
    end

    def self.format_latency(latency_in_seconds : Float64) : String
      if latency_in_seconds >= 1
        "#{latency_in_seconds.round(2)}s"
      else
        "#{(latency_in_seconds * 1000).round(2)}ms"
      end
    end
  end

  # Class to handle overtime series data
  class OvertimeSeries
    alias SeriesData = Array(NamedTuple(x: String, y: Float64 | Int64))
    alias Series = NamedTuple(name: String, type: String, data: SeriesData)

    property overtime_series : Array(Series) = [] of Series

    def initialize
      @overtime_series << {name: "Enqueued", type: "column", data: SeriesData.new(10)}
      @overtime_series << {name: "Completed", type: "line", data: SeriesData.new(10)}
    end

    def update(enqueued : Float64 | Int64, jobs_completed_per_second : Float64 | Int64)
      current_time = Time.local.to_rfc3339
      enqueued_series = @overtime_series.first
      completed_series = @overtime_series.last

      enqueued_series[:data] << {x: current_time, y: enqueued}
      completed_series[:data] << {x: current_time, y: jobs_completed_per_second}

      enqueued_series[:data].shift if enqueued_series[:data].size > 10
      completed_series[:data].shift if completed_series[:data].size > 10
    end
  end

  class MetricsService
    alias QueueMetricsData = Hash(String, String | Float64 | Int64)
    alias GlobalMetricsData = Hash(String, RedisInfo::Data | Array(OvertimeSeries::Series) | QueueMetricsData)

    NON_METRIC_KEYS = %w[
      instance_id
      process_id
      last_updated
      started_at
      throttle_limit
      name
      job_type
      status
      throttle_period
      redis_info
      overtime_series
    ]
    AVERAGES_METRICS = %w[
      jobs_completed_per_second
      errors_per_second
      enqueued_per_second
      job_wait_time
      job_execution_time
      worker_utilization
      error_rate_trend
      failed_job_rate
      percent_completed
      percent_retried
      percent_dead percent_busy
    ]

    @redis : Redis::PooledClient
    @queues : Hash(String, JoobQ::BaseQueue)
    @instance_id : String
    @process_id : Int64
    @overtime_series : OvertimeSeries

    # Initialize the manager with Redis and queue details
    def initialize(instance_id : String = System.hostname)
      @redis = RedisStore.instance.redis
      @queues = JoobQ.config.queues
      @instance_id = instance_id
      @process_id = Process.pid
      @overtime_series = OvertimeSeries.new
    end

    # Aggregate metrics across all queues
    def all_queue_metrics : Hash(String, QueueMetricsData)
      keys_pattern = "joobq:metrics:*"
      keys = scan_keys(keys_pattern)
      queue_metrics_data = {} of String => QueueMetricsData

      keys.each do |key|
        queue_name = key.split(":").last
        queue_metrics_data[queue_name] = aggregate_queue_metrics(key)
      end

      queue_metrics_data
    end

    # Get metrics for a specific queue
    def get_metrics_for(queue_name : String)
      queue_key = "joobq:metrics:*:#{queue_name}"
      aggregate_queue_metrics(queue_key)
    end

    # Aggregate global metrics across all queues
    def global_metrics : GlobalMetricsData
      global_keys_pattern = "joobq:metrics:*"
      result = GlobalMetricsData.new
      aggregated_metrics = aggregate_queue_metrics(global_keys_pattern)
      # Calculate averages
      result["stats"] = aggregated_metrics

      # Update overtime series with aggregated data
      @overtime_series.update(
        aggregated_metrics["current_size"].to_i64,
        aggregated_metrics["jobs_completed_per_second"].to_f64
      )

      # Add overtime series to global metrics
      result["overtime_series"] = @overtime_series.overtime_series
      result["redis_info"] = RedisInfo.info
      result
    end

    # Aggregate metrics for a specific queue across all instances
    private def aggregate_queue_metrics(keys_pattern = "joobq:metrics:*") : QueueMetricsData
      all_keys = scan_keys(keys_pattern)
      aggregated = Hash(String, Float64 | Int64).new
      data = initialize_metric_store
      count = all_keys.size

      all_keys.each do |key|
        @redis.hgetall(key).each do |field, value|
          if NON_METRIC_KEYS.includes?(field)
            data[field] = value
          else
            aggregated[field] ||= 0_i64

            val = value.includes?(".") ? value.to_f64 : value.to_i64
            aggregated[field] += val
          end
        end
      end

      aggregated.each do |field, value|
        data[field] = value
      end

      # Average the metrics
      calculate_averages(data, count)
    end

    # Efficiently scan Redis keys
    private def scan_keys(pattern : String) : Array(String)
      keys = [] of String
      cursor = "0"

      loop do
        response = @redis.scan(cursor, match: pattern, count: 1000)
        cursor = response[0].to_s
        keys += response[1].as(Array(Redis::RedisValue)).map(&.to_s)
        break if cursor == "0"
      end

      keys
    end

    # Initialize a default metrics hash
    private def initialize_metric_store : QueueMetricsData
      {
        "name"                     => "Global",
        "total_workers"             => 0_i64,
        "current_size"              => 0_i64,
        "completed"                 => 0_i64,
        "retried"                   => 0_i64,
        "dead"                      => 0_i64,
        "running_workers"           => 0_i64,
        "jobs_completed_per_second" => 0.0,
        "queue_reduction_rate"      => 0.0,
        "errors_per_second"         => 0.0,
        "enqueued_per_second"       => 0.0,
        "job_wait_time"             => 0.0,
        "job_execution_time"        => 0.0,
        "worker_utilization"        => 0.0,
        "error_rate_trend"          => 0.0,
        "failed_job_rate"           => 0.0,
        "average_jobs_in_flight"    => 0.0,
        "percent_completed"         => 0.0,
        "percent_retried"           => 0.0,
        "percent_dead"              => 0.0,
        "percent_busy"              => 0.0,
      }
    end

    # Calculate averages for specific metrics
    private def calculate_averages(metrics : QueueMetricsData, count : Int32) : QueueMetricsData
      return metrics if count <= 0

      AVERAGES_METRICS.each do |key|
        metrics[key] = (metrics[key].as(Int64 | Float64) / count).round(2)
      end

      metrics
    end
  end
end
