module JoobQUI
  class Dashboard::IndexPage
    include Response
    include Templates::Renderable
    # Include BaseService methods for Redis connection optimization

    @metrics_service : JoobQPro::MetricsService = JoobQPro::MetricsService.new
    @job_repository : JobRepository = JobRepository.new
    @percentile_tracker : JoobQPro::Percentiles::PercentileTracker = JoobQPro::Percentiles::PercentileTracker.instance
    @alert_manager : JoobQPro::Alerting::AlertManager = JoobQPro::Alerting::AlertManager.instance

    # Execute Redis operation with connection pool optimization
    private def with_redis_connection(operation_name : String, &block)
      RedisConnectionService.with_optimized_connection(operation_name, &block)
    end

    # Get current user's subscription status
    private def get_subscription_info
      session = JoobQUI.session.current_session
      return default_subscription_info unless session.authenticated?

      user_id = session.user_id
      return default_subscription_info unless user_id

      subscription = SubscriptionRecord.find_by_account(user_id)
      return default_subscription_info unless subscription

      result = {} of String => String | Bool | Int32
      result["has_subscription"] = true
      result["plan"] = subscription.plan
      result["status"] = subscription.status
      result["is_pro"] = subscription.pro?
      result["is_beta"] = subscription.beta?
      result["days_remaining"] = subscription.period_days_remaining || 0
      result
    rescue
      default_subscription_info
    end

    private def default_subscription_info
      result = {} of String => String | Bool | Int32
      result["has_subscription"] = false
      result["plan"] = "free"
      result["is_pro"] = false
      result["is_beta"] = false
      result["days_remaining"] = 0
      result
    end

    # Get per-queue percentile analytics
    private def get_queue_percentiles : Array(Hash(String, String | Float64))
      queue_data = @percentile_tracker.all_queue_percentiles
      results = [] of Hash(String, String | Float64)

      queue_data.each do |queue_name, percentiles|
        wait_time = percentiles.wait_time
        exec_time = percentiles.execution_time
        next unless wait_time && exec_time

        entry = {} of String => String | Float64
        entry["name"] = queue_name
        entry["wait_p50"] = wait_time.p50
        entry["wait_p95"] = wait_time.p95
        entry["wait_p99"] = wait_time.p99
        entry["exec_p50"] = exec_time.p50
        entry["exec_p95"] = exec_time.p95
        entry["exec_p99"] = exec_time.p99
        entry["wait_p99_fmt"] = JoobQUI::NumberFormatter.format_duration(wait_time.p99)
        entry["exec_p99_fmt"] = JoobQUI::NumberFormatter.format_duration(exec_time.p99)
        entry["sample_count"] = wait_time.count.to_s
        results << entry
      end

      results.sort_by! { |entry| -(entry["exec_p99"].as(Float64)) }
      results
    rescue
      [] of Hash(String, String | Float64)
    end

    # Get historical percentile snapshots for trend display
    private def get_historical_percentiles(count : Int32 = 12) : Array(Hash(String, String | Float64 | Int64))
      snapshots = @percentile_tracker.historical_snapshots(count)
      snapshots.map do |snapshot|
        {
          "timestamp"     => snapshot.timestamp.to_unix,
          "timestamp_fmt" => snapshot.timestamp.to_s("%H:%M"),
          "wait_p99"      => snapshot.global_wait_time.p99,
          "exec_p99"      => snapshot.global_execution_time.p99,
          "wait_p99_fmt"  => JoobQUI::NumberFormatter.format_duration(snapshot.global_wait_time.p99),
          "exec_p99_fmt"  => JoobQUI::NumberFormatter.format_duration(snapshot.global_execution_time.p99),
        }
      end
    rescue
      [] of Hash(String, String | Float64 | Int64)
    end

    def render
      # Get fresh global metrics with all aggregated data
      global_metrics = @metrics_service.global_metrics

      # Format the metrics data for display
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

      # Get global percentiles
      global_percentiles = @percentile_tracker.global_percentiles

      # Get alert summary and active alerts (convert to hashes for Crinja)
      alert_summary = format_alert_summary(@alert_manager.summary)
      active_alerts = @alert_manager.active_alerts.map { |alert| format_alert(alert) }

      view data: {
        stats: {
          "stats"           => formatted_stats,
          "redis_info"      => global_metrics["redis_info"],
          "overtime_series" => global_metrics["overtime_series"],
        },
        percentiles: {
          "wait_time"      => format_percentiles(global_percentiles.wait_time),
          "execution_time" => format_percentiles(global_percentiles.execution_time),
        },
        alerts: {
          "summary" => alert_summary,
          "active"  => active_alerts,
        },
        subscription:           get_subscription_info,
        queue_percentiles:      get_queue_percentiles,
        historical_percentiles: get_historical_percentiles,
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

    private def format_percentiles(stats : JoobQPro::Percentiles::PercentileStats) : Hash(String, String)
      {
        "p50"   => JoobQUI::NumberFormatter.format_duration(stats.p50),
        "p95"   => JoobQUI::NumberFormatter.format_duration(stats.p95),
        "p99"   => JoobQUI::NumberFormatter.format_duration(stats.p99),
        "mean"  => JoobQUI::NumberFormatter.format_duration(stats.mean),
        "count" => stats.count.to_s,
      }
    end

    private def format_alert_summary(summary : JoobQPro::Alerting::AlertSummary) : Hash(String, Int32)
      {
        "total_rules"     => summary.total_rules,
        "enabled_rules"   => summary.enabled_rules,
        "active_alerts"   => summary.active_alerts,
        "pending_alerts"  => summary.pending_alerts,
        "critical_alerts" => summary.critical_alerts,
        "error_alerts"    => summary.error_alerts,
        "warning_alerts"  => summary.warning_alerts,
        "info_alerts"     => summary.info_alerts,
      }
    end

    private def format_alert(alert : JoobQPro::Alerting::Alert) : Hash(String, String | Float64)
      {
        "id"            => alert.id,
        "rule_name"     => alert.rule_name,
        "severity"      => alert.severity.to_s.downcase,
        "metric"        => alert.metric,
        "current_value" => alert.current_value,
        "threshold"     => alert.threshold,
        "message"       => alert.message,
        "triggered_at"  => alert.triggered_at.to_s,
      }
    end
  end
end
