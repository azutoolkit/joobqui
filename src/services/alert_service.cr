module JoobQUI
  class AlertService < BaseService
    @alert_manager : JoobQPro::Alerting::AlertManager = JoobQPro::Alerting::AlertManager.instance

    def list_rules : Array(JoobQPro::Alerting::AlertRule)
      @alert_manager.rules
    end

    def get_rule(id : String) : JoobQPro::Alerting::AlertRule?
      @alert_manager.get_rule(id)
    end

    def create_rule(
      name : String,
      metric : String,
      operator : String,
      threshold : Float64,
      severity : String,
      duration_seconds : Int32 = 0,
      queue : String? = nil,
      description : String = "",
    ) : Hash(String, String | Bool)
      execute_operation("create_alert_rule") do
        alert_operator = parse_operator(operator)
        alert_severity = parse_severity(severity)
        queue_value = queue.try { |q| q.empty? ? nil : q }

        rule = JoobQPro::Alerting::AlertRule.new(
          name: name,
          metric: metric,
          operator: alert_operator,
          threshold: threshold,
          duration: duration_seconds.seconds,
          severity: alert_severity,
          description: description,
          queue: queue_value,
        )

        @alert_manager.add_rule(rule)

        Log.info { "Alert rule created: #{name} (#{metric} #{operator} #{threshold})" }
        success_response("Alert rule '#{name}' created successfully")
      end
    end

    def toggle_rule(id : String, enabled : Bool) : Hash(String, String | Bool)
      execute_operation("toggle_alert_rule") do
        @alert_manager.set_rule_enabled(id, enabled)

        action = enabled ? "enabled" : "disabled"
        Log.info { "Alert rule #{id} #{action}" }
        success_response("Alert rule #{action}")
      end
    end

    def delete_rule(id : String) : Hash(String, String | Bool)
      execute_operation("delete_alert_rule") do
        @alert_manager.remove_rule(id)

        Log.info { "Alert rule #{id} deleted" }
        success_response("Alert rule deleted")
      end
    end

    def acknowledge_alert(alert_id : String, by : String) : Hash(String, String | Bool)
      execute_operation("acknowledge_alert") do
        @alert_manager.acknowledge_alert(alert_id, by)

        Log.info { "Alert #{alert_id} acknowledged by #{by}" }
        success_response("Alert acknowledged")
      end
    end

    def active_alerts : Array(JoobQPro::Alerting::Alert)
      @alert_manager.active_alerts
    end

    def alert_history(limit : Int32 = 50) : Array(JoobQPro::Alerting::Alert)
      @alert_manager.alert_history(limit)
    end

    def summary : JoobQPro::Alerting::AlertSummary
      @alert_manager.summary
    end

    def available_metrics : Array(Hash(String, String))
      [
        {"id" => "error_rate_trend", "label" => "Error Rate (%)", "unit" => "%"},
        {"id" => "failed_job_rate", "label" => "Failed Job Rate (%)", "unit" => "%"},
        {"id" => "worker_utilization", "label" => "Worker Utilization (%)", "unit" => "%"},
        {"id" => "current_size", "label" => "Queue Size (jobs)", "unit" => "jobs"},
        {"id" => "jobs_completed_per_second", "label" => "Throughput (jobs/sec)", "unit" => "j/s"},
        {"id" => "errors_per_second", "label" => "Error Rate (errors/sec)", "unit" => "err/s"},
        {"id" => "job_wait_time", "label" => "Wait Time (seconds)", "unit" => "s"},
        {"id" => "job_execution_time", "label" => "Execution Time (seconds)", "unit" => "s"},
      ]
    end

    def available_operators : Array(Hash(String, String))
      [
        {"id" => "greater_than", "label" => ">", "description" => "Greater than"},
        {"id" => "greater_than_or_equal", "label" => ">=", "description" => "Greater than or equal"},
        {"id" => "less_than", "label" => "<", "description" => "Less than"},
        {"id" => "less_than_or_equal", "label" => "<=", "description" => "Less than or equal"},
        {"id" => "equal", "label" => "==", "description" => "Equal to"},
        {"id" => "not_equal", "label" => "!=", "description" => "Not equal to"},
      ]
    end

    def available_severities : Array(Hash(String, String))
      [
        {"id" => "info", "label" => "Info"},
        {"id" => "warning", "label" => "Warning"},
        {"id" => "error", "label" => "Error"},
        {"id" => "critical", "label" => "Critical"},
      ]
    end

    private def parse_operator(op : String) : JoobQPro::Alerting::AlertOperator
      case op
      when "greater_than"          then JoobQPro::Alerting::AlertOperator::GreaterThan
      when "greater_than_or_equal" then JoobQPro::Alerting::AlertOperator::GreaterThanOrEqual
      when "less_than"             then JoobQPro::Alerting::AlertOperator::LessThan
      when "less_than_or_equal"    then JoobQPro::Alerting::AlertOperator::LessThanOrEqual
      when "equal"                 then JoobQPro::Alerting::AlertOperator::Equal
      when "not_equal"             then JoobQPro::Alerting::AlertOperator::NotEqual
      else                              JoobQPro::Alerting::AlertOperator::GreaterThan
      end
    end

    private def parse_severity(severity : String) : JoobQPro::Alerting::AlertSeverity
      case severity
      when "info"     then JoobQPro::Alerting::AlertSeverity::Info
      when "warning"  then JoobQPro::Alerting::AlertSeverity::Warning
      when "error"    then JoobQPro::Alerting::AlertSeverity::Error
      when "critical" then JoobQPro::Alerting::AlertSeverity::Critical
      else                 JoobQPro::Alerting::AlertSeverity::Warning
      end
    end
  end
end
