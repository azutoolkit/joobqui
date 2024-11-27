module JoobQ
  module Middleware
    class Metrics
      include Middleware
      class_getter instance : Metrics = new

      # A hash to store Metrics objects per queue instance
      getter metrics_by_queue : Hash(String, JoobQ::Metrics)
      getter metrics_collector : MetricsCollector

      def initialize
        @metrics_by_queue = Hash(String, JoobQ::Metrics).new
        @metrics_collector = MetricsCollector.new(@metrics_by_queue)
        @metrics_collector.start_metrics_collection
        register_endpoints
      end

      def matches?(job : Job, queue : BaseQueue) : Bool
        @metrics_by_queue[queue.name] ||= JoobQ::Metrics.new(
          name: queue.name,
          job_type: queue.job_type,
          total_workers: queue.total_workers,
          running_workers: queue.running_workers,
          status: queue.status,
          throttle_limit: queue.throttle_limit
        )
        true # Apply to all jobs and queues by default
      end

      def call(job : Job, queue : BaseQueue, next_middleware : ->) : Nil
        # Fetch or initialize Metrics for the specific queue instance
        metrics = @metrics_by_queue[queue.name]
        metrics.current_size = queue.size
        metrics.increment_busy
        wait_time = Time.monotonic - job.enqueue_time
        metrics.add_job_wait_time(wait_time)

        start_time = Time.monotonic
        begin
          next_middleware.call
          execution_time = Time.monotonic - start_time
          metrics.add_job_execution_time(execution_time)
          metrics.increment_completed
        rescue ex : Exception
          execution_time = Time.monotonic - start_time
          metrics.add_job_execution_time(execution_time)
          raise ex
        ensure
          metrics.decrement_busy
        end
      end

      private def register_endpoints
        APIHandler.register_endpoint "GET", "/joobq/queues", ->(context : HTTP::Server::Context) do
          context.response.content_type = "application/json"
          context.response.print(MetricsService.new.all_queue_metrics.to_json)
        end

        APIHandler.register_endpoint "GET", "/joobq/metrics", ->(context : HTTP::Server::Context) do
          context.response.content_type = "application/json"
          context.response.print(MetricsService.new.global_metrics.to_json)
        end
      end
    end
  end
end
