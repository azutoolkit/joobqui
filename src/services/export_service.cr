module JoobQUI
  class ExportService < BaseService
    @metrics_service : JoobQPro::MetricsService = JoobQPro::MetricsService.new
    @percentile_tracker : JoobQPro::Percentiles::PercentileTracker = JoobQPro::Percentiles::PercentileTracker.instance

    def export_queue_metrics(format : String = "json") : String
      metrics = @metrics_service.all_queue_metrics

      case format
      when "csv"
        queue_metrics_to_csv(metrics)
      else
        queue_metrics_to_json(metrics)
      end
    end

    def export_global_metrics(format : String = "json") : String
      global = @metrics_service.global_metrics

      case format
      when "csv"
        global_metrics_to_csv(global)
      else
        stats = global["stats"]?
        if stats.is_a?(Hash(String, String | Float64 | Int64))
          stats.to_json
        else
          "{}"
        end
      end
    end

    def export_percentiles(format : String = "json") : String
      queue_data = @percentile_tracker.all_queue_percentiles
      global = @percentile_tracker.global_percentiles

      case format
      when "csv"
        percentiles_to_csv(queue_data, global)
      else
        percentiles_to_json(queue_data, global)
      end
    end

    def export_alert_history(format : String = "json") : String
      manager = JoobQPro::Alerting::AlertManager.instance
      alerts = manager.alert_history(200)

      case format
      when "csv"
        alerts_to_csv(alerts)
      else
        alerts_to_json(alerts)
      end
    end

    def content_type(format : String) : String
      case format
      when "csv" then "text/csv"
      else            "application/json"
      end
    end

    def file_extension(format : String) : String
      case format
      when "csv" then "csv"
      else            "json"
      end
    end

    private def queue_metrics_to_json(metrics : Hash(String, JoobQPro::MetricsService::QueueMetricsData)) : String
      result = [] of Hash(String, String | Float64 | Int64)
      metrics.each do |queue_name, data|
        entry = {} of String => String | Float64 | Int64
        entry["queue"] = queue_name
        data.each do |key, value|
          entry[key] = value
        end
        result << entry
      end
      result.to_json
    end

    private def queue_metrics_to_csv(metrics : Hash(String, JoobQPro::MetricsService::QueueMetricsData)) : String
      headers = [
        "queue", "current_size", "completed", "retried", "dead", "busy",
        "jobs_completed_per_second", "errors_per_second",
        "worker_utilization", "error_rate_trend", "failed_job_rate",
        "job_wait_time", "job_execution_time",
      ]

      String.build do |csv|
        csv << headers.join(",") << "\n"
        metrics.each do |queue_name, data|
          row = [queue_name]
          headers[1..].each do |header|
            row << (data[header]?.try(&.to_s) || "0")
          end
          csv << row.join(",") << "\n"
        end
      end
    end

    private def global_metrics_to_csv(global : JoobQPro::MetricsService::GlobalMetricsData) : String
      stats = global["stats"]?
      String.build do |csv|
        csv << "metric,value\n"
        if stats.is_a?(Hash(String, String | Float64 | Int64))
          stats.each do |key, value|
            csv << "#{key},#{value}\n"
          end
        end
      end
    end

    private def percentiles_to_json(queue_data, global) : String
      result = {} of String => Hash(String, Hash(String, Float64))

      queue_data.each do |queue_name, percentiles|
        wait = percentiles.wait_time
        exec = percentiles.execution_time
        next unless wait && exec

        result[queue_name] = {
          "wait_time" => {
            "p50" => wait.p50, "p95" => wait.p95, "p99" => wait.p99,
            "mean" => wait.mean, "min" => wait.min, "max" => wait.max,
          },
          "execution_time" => {
            "p50" => exec.p50, "p95" => exec.p95, "p99" => exec.p99,
            "mean" => exec.mean, "min" => exec.min, "max" => exec.max,
          },
        }
      end

      result["_global"] = {
        "wait_time" => {
          "p50" => global.wait_time.p50, "p95" => global.wait_time.p95, "p99" => global.wait_time.p99,
          "mean" => global.wait_time.mean, "min" => global.wait_time.min, "max" => global.wait_time.max,
        },
        "execution_time" => {
          "p50" => global.execution_time.p50, "p95" => global.execution_time.p95, "p99" => global.execution_time.p99,
          "mean" => global.execution_time.mean, "min" => global.execution_time.min, "max" => global.execution_time.max,
        },
      }

      result.to_json
    end

    private def percentiles_to_csv(queue_data, global) : String
      headers = ["queue", "type", "p50", "p95", "p99", "mean", "min", "max"]

      String.build do |csv|
        csv << headers.join(",") << "\n"

        queue_data.each do |queue_name, percentiles|
          wait = percentiles.wait_time
          exec = percentiles.execution_time
          next unless wait && exec

          csv << [queue_name, "wait_time", wait.p50, wait.p95, wait.p99, wait.mean, wait.min, wait.max].join(",") << "\n"
          csv << [queue_name, "execution_time", exec.p50, exec.p95, exec.p99, exec.mean, exec.min, exec.max].join(",") << "\n"
        end

        csv << ["_global", "wait_time", global.wait_time.p50, global.wait_time.p95, global.wait_time.p99, global.wait_time.mean, global.wait_time.min, global.wait_time.max].join(",") << "\n"
        csv << ["_global", "execution_time", global.execution_time.p50, global.execution_time.p95, global.execution_time.p99, global.execution_time.mean, global.execution_time.min, global.execution_time.max].join(",") << "\n"
      end
    end

    private def alerts_to_json(alerts : Array(JoobQPro::Alerting::Alert)) : String
      alerts.map do |alert|
        {
          "id"            => alert.id,
          "rule_name"     => alert.rule_name,
          "severity"      => alert.severity.to_s.downcase,
          "status"        => alert.status.to_s.downcase,
          "metric"        => alert.metric,
          "current_value" => alert.current_value.to_s,
          "threshold"     => alert.threshold.to_s,
          "message"       => alert.message,
          "triggered_at"  => alert.triggered_at.to_rfc3339,
          "queue"         => alert.queue || "",
        }
      end.to_json
    end

    private def alerts_to_csv(alerts : Array(JoobQPro::Alerting::Alert)) : String
      headers = ["id", "rule_name", "severity", "status", "metric", "current_value", "threshold", "message", "triggered_at", "queue"]

      String.build do |csv|
        csv << headers.join(",") << "\n"
        alerts.each do |alert|
          row = [
            alert.id,
            csv_escape(alert.rule_name),
            alert.severity.to_s.downcase,
            alert.status.to_s.downcase,
            alert.metric,
            alert.current_value.to_s,
            alert.threshold.to_s,
            csv_escape(alert.message),
            alert.triggered_at.to_rfc3339,
            alert.queue || "",
          ]
          csv << row.join(",") << "\n"
        end
      end
    end

    private def csv_escape(value : String) : String
      if value.includes?(",") || value.includes?("\"") || value.includes?("\n")
        "\"#{value.gsub("\"", "\"\"")}\""
      else
        value
      end
    end
  end
end
