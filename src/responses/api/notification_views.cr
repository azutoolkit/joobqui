require "json"

# Wire shapes of alerts, their rules and the channels they are sent to. Times are Unix milliseconds, as elsewhere.
# `Channel` has no field for a URL or key: only the host of the URL and whether a key is set.
module JoobQUI::Api::Views
  @[JSON::Serializable::Options(emit_nulls: true)]
  record Alert, id : String, rule_id : String, rule_name : String, status : String, severity : String, metric : String,
    current_value : Float64, threshold : Float64, queue : String?, message : String, triggered_at : Int64,
    resolved_at : Int64?, acknowledged_at : Int64?, acknowledged_by : String? do
    include JSON::Serializable

    def self.from(alert : JoobQPro::Alerting::Alert) : Alert
      new(alert.id, alert.rule_id, alert.rule_name, alert.status.to_s.underscore, alert.severity.to_s.underscore, alert.metric,
        alert.current_value, alert.threshold, alert.queue, alert.message, alert.triggered_at.to_unix_ms,
        alert.resolved_at.try(&.to_unix_ms), alert.acknowledged_at.try(&.to_unix_ms), alert.acknowledged_by)
    end
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record AlertRule, id : String, name : String, description : String, metric : String, operator : String, threshold : Float64,
    duration_seconds : Int64, severity : String, queue : String?, enabled : Bool, created_at : Int64, builtin : Bool do
    include JSON::Serializable

    def self.from(rule : JoobQPro::Alerting::AlertRule, builtin : Bool) : AlertRule
      new(rule.id, rule.name, rule.description, rule.metric, rule.operator.to_s.underscore, rule.threshold,
        rule.duration.total_seconds.to_i64, rule.severity.to_s.underscore, rule.queue, rule.enabled, rule.created_at.to_unix_ms, builtin)
    end
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record PendingAlert, rule_id : String, rule_name : String, started_at : Int64, remaining_seconds : Float64, last_value : Float64 do
    include JSON::Serializable

    def self.from(info : JoobQPro::Alerting::PendingAlertInfo) : PendingAlert
      new(info.rule_id, info.rule_name, info.started_at.to_unix_ms, info.duration_remaining_seconds.clamp(0.0, Float64::MAX), info.last_value)
    end
  end

  record AlertSummary, total_rules : Int32, enabled_rules : Int32, active : Int32, pending : Int32, critical : Int32,
    error : Int32, warning : Int32, info : Int32, last_evaluation : Int64 do
    include JSON::Serializable

    def self.from(summary : JoobQPro::Alerting::AlertSummary) : AlertSummary
      new(summary.total_rules, summary.enabled_rules, summary.active_alerts, summary.pending_alerts, summary.critical_alerts,
        summary.error_alerts, summary.warning_alerts, summary.info_alerts, summary.last_evaluation.to_unix_ms)
    end
  end

  record AlertOverview, summary : AlertSummary, active : Array(Alert), pending : Array(PendingAlert), recent : Array(Alert) do
    include JSON::Serializable
  end

  record Option, id : String, label : String do
    include JSON::Serializable
  end

  record AlertOptions, metrics : Array(Option), operators : Array(Option), severities : Array(Option) do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record Channel, id : Int64, name : String, kind : String, enabled : Bool, min_severity : String, email : String?,
    url_host : String?, has_secret : Bool do
    include JSON::Serializable

    def self.from(destination : Notifications::Destination) : Channel
      host = destination.target.try { |text| URI.parse(text).host rescue nil }
      new(destination.id || 0_i64, destination.name, destination.kind.wire, destination.enabled?,
        destination.min_severity.to_s.underscore, destination.email, host, !destination.secret.to_s.empty?)
    end
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record ChannelTest, ok : Bool, attempts : Int32, status : Int32?, error : String? do
    include JSON::Serializable
  end
end
