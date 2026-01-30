module JoobQUI
  class Alerts::IndexPage
    include Response
    include Templates::Renderable

    @service : AlertService = AlertService.new
    @flash_success : String
    @flash_error : String

    def initialize(@flash_success : String = "", @flash_error : String = "")
    end

    def render
      rules = @service.list_rules
      active = @service.active_alerts
      history = @service.alert_history(20)
      alert_summary = @service.summary

      view data: {
        flash_success: !@flash_success.empty?,
        flash_error:   !@flash_error.empty?,
        rules:         format_rules(rules),
        active:        format_alerts(active),
        history:       format_alerts(history),
        metrics:       @service.available_metrics,
        operators:     @service.available_operators,
        severities:    @service.available_severities,
        queues:        format_queues,
        summary:       {
          "total_rules"     => alert_summary.total_rules,
          "enabled_rules"   => alert_summary.enabled_rules,
          "active_alerts"   => alert_summary.active_alerts,
          "pending_alerts"  => alert_summary.pending_alerts,
          "critical_alerts" => alert_summary.critical_alerts,
          "error_alerts"    => alert_summary.error_alerts,
          "warning_alerts"  => alert_summary.warning_alerts,
          "info_alerts"     => alert_summary.info_alerts,
        },
      }
    end

    private def format_rules(rules : Array(JoobQPro::Alerting::AlertRule)) : Array(Hash(String, String | Bool | Float64))
      rules.map do |rule|
        entry = {} of String => String | Bool | Float64
        entry["id"] = rule.id
        entry["name"] = rule.name
        entry["description"] = rule.description
        entry["metric"] = rule.metric
        entry["operator"] = rule.operator.to_s
        entry["operator_symbol"] = operator_symbol(rule.operator)
        entry["threshold"] = rule.threshold
        entry["duration"] = rule.duration.total_seconds.to_s
        entry["severity"] = rule.severity.to_s.downcase
        entry["queue"] = rule.queue || "All queues"
        entry["enabled"] = rule.enabled
        entry["condition"] = "#{rule.metric} #{operator_symbol(rule.operator)} #{rule.threshold}"
        entry
      end
    end

    private def format_alerts(alerts : Array(JoobQPro::Alerting::Alert)) : Array(Hash(String, String | Float64))
      alerts.map do |alert|
        {
          "id"            => alert.id,
          "rule_name"     => alert.rule_name,
          "severity"      => alert.severity.to_s.downcase,
          "status"        => alert.status.to_s.downcase,
          "metric"        => alert.metric,
          "current_value" => alert.current_value,
          "threshold"     => alert.threshold,
          "message"       => alert.message,
          "triggered_at"  => alert.triggered_at.to_s("%Y-%m-%d %H:%M:%S"),
          "queue"         => alert.queue || "Global",
        }
      end
    end

    private def format_queues : Array(Hash(String, String))
      JoobQ.queues.keys.map do |name|
        {"id" => name, "label" => name}
      end
    rescue
      [] of Hash(String, String)
    end

    private def operator_symbol(op : JoobQPro::Alerting::AlertOperator) : String
      case op
      when .greater_than?          then ">"
      when .greater_than_or_equal? then ">="
      when .less_than?             then "<"
      when .less_than_or_equal?    then "<="
      when .equal?                 then "=="
      when .not_equal?             then "!="
      else                              "?"
      end
    end
  end
end
