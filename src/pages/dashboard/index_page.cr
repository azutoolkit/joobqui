module JoobQUI
  class Dashboard::IndexPage
    include Response
    include Templates::Renderable

    @metrics_service : JoobQPro::MetricsService = JoobQPro::MetricsService.new
    @job_repository : JobRepository = JobRepository.new

    def render
      # Get fresh global metrics to avoid cached overtime series data
      global_metrics = @metrics_service.global_metrics

      # Force refresh of current_size and completed metrics from actual queue data
      stats_data = global_metrics["stats"].as(Hash(String, String | Float64 | Int64))

      # Get actual current queue sizes and completed counts from Redis
      actual_current_size = 0_i64
      actual_completed = 0_i64

      # Sum up actual queue sizes from all queues
      JoobQ.queues.each do |queue_name, queue|
        actual_current_size += queue.size
      end

      # Get completed count from Redis stats
      redis = JoobQ::RedisStore.instance.redis
      completed_stats = redis.hgetall("joobq:stats:completed")
      completed_stats.each do |queue_name, count|
        actual_completed += count.to_i64
      end

      # Update the metrics with actual current values
      stats_data["current_size"] = actual_current_size
      stats_data["completed"] = actual_completed

      # Create a fresh overtime series for this request to avoid stale data
      fresh_overtime_series = JoobQPro::OvertimeSeries.new
      fresh_overtime_series.update(
        actual_current_size,
        stats_data["jobs_completed_per_second"].to_f64
      )

      # Replace the cached overtime series with fresh data
      global_metrics["overtime_series"] = fresh_overtime_series.overtime_series

      formatted_stats = format_metrics_data(global_metrics["stats"].as(Hash(String, String | Float64 | Int64)))

      # Get actual job counts from Redis
      job_counts = @job_repository.get_all_state_counts

      # Add the actual counts to formatted_stats
      formatted_stats["delayed_count"] = job_counts["delayed"].to_i64
      formatted_stats["retrying_count"] = job_counts["retrying"].to_i64
      formatted_stats["processing_count"] = job_counts["processing"].to_i64
      formatted_stats["failed_count"] = job_counts["failed"].to_i64

      # Format the new counts
      formatted_stats["delayed_count_formatted"] = JoobQUI::NumberFormatter.format_display(job_counts["delayed"].as(Int32).to_i64)
      formatted_stats["retrying_count_formatted"] = JoobQUI::NumberFormatter.format_display(job_counts["retrying"].as(Int32).to_i64)
      formatted_stats["processing_count_formatted"] = JoobQUI::NumberFormatter.format_display(job_counts["processing"].as(Int32).to_i64)
      formatted_stats["failed_count_formatted"] = JoobQUI::NumberFormatter.format_display(job_counts["failed"].as(Int32).to_i64)

      view data: {
        stats: {
          "stats"           => formatted_stats,
          "redis_info"      => global_metrics["redis_info"],
          "overtime_series" => global_metrics["overtime_series"],
        },
      }
    end

    private def format_metrics_data(stats : Hash(String, String | Float64 | Int64)) : Hash(String, String | Float64 | Int64)
      formatted = stats.dup

      # Format numeric values for display
      formatted["current_size_formatted"] = JoobQUI::NumberFormatter.format_display(stats["current_size"].as(Int64 | Float64))
      formatted["completed_formatted"] = JoobQUI::NumberFormatter.format_display(stats["completed"].as(Int64 | Float64))
      formatted["retried_formatted"] = JoobQUI::NumberFormatter.format_display(stats["retried"].as(Int64 | Float64))
      formatted["dead_formatted"] = JoobQUI::NumberFormatter.format_display(stats["dead"].as(Int64 | Float64))

      # Format percentage values
      formatted["percent_completed_formatted"] = JoobQUI::NumberFormatter.format_percentage(stats["percent_completed"].as(Float64))
      formatted["percent_retried_formatted"] = JoobQUI::NumberFormatter.format_percentage(stats["percent_retried"].as(Float64))
      formatted["percent_dead_formatted"] = JoobQUI::NumberFormatter.format_percentage(stats["percent_dead"].as(Float64))
      formatted["percent_busy_formatted"] = JoobQUI::NumberFormatter.format_percentage(stats["percent_busy"].as(Float64))
      formatted["worker_utilization_formatted"] = JoobQUI::NumberFormatter.format_percentage(stats["worker_utilization"].as(Float64))
      formatted["error_rate_trend_formatted"] = JoobQUI::NumberFormatter.format_percentage(stats["error_rate_trend"].as(Float64))
      formatted["failed_job_rate_formatted"] = JoobQUI::NumberFormatter.format_percentage(stats["failed_job_rate"].as(Float64))

      # Format rate values
      formatted["jobs_completed_per_second_formatted"] = JoobQUI::NumberFormatter.format_rate(stats["jobs_completed_per_second"].as(Float64), " j/s")
      formatted["errors_per_second_formatted"] = JoobQUI::NumberFormatter.format_rate(stats["errors_per_second"].as(Float64), " err/s")
      formatted["enqueued_per_second_formatted"] = JoobQUI::NumberFormatter.format_rate(stats["enqueued_per_second"].as(Float64), " enq/s")
      formatted["queue_reduction_rate_formatted"] = JoobQUI::NumberFormatter.format_rate(stats["queue_reduction_rate"].as(Float64), " jobs/s")

      # Format time values
      formatted["job_wait_time_formatted"] = JoobQUI::NumberFormatter.format_duration(stats["job_wait_time"].as(Float64))
      formatted["job_execution_time_formatted"] = JoobQUI::NumberFormatter.format_duration(stats["job_execution_time"].as(Float64))

      # Format average jobs in flight
      formatted["average_jobs_in_flight_formatted"] = JoobQUI::NumberFormatter.format_display(stats["average_jobs_in_flight"].as(Float64))

      formatted
    end
  end
end
