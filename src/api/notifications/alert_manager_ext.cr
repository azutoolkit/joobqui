module JoobQPro::Alerting
  class AlertManager
    # Ends a rule's standing alert the way the manager itself does when the condition clears: the alert is resolved, goes into
    # the history and its handlers hear of it. `remove_rule` would drop it silently, and a page that was sent for it would
    # never be closed. Returns the resolved alert, or nil when nothing was firing.
    def retire_rule(rule_id : String) : Alert?
      @mutex.synchronize do
        @pending_alerts.delete(rule_id)
        active = @active_alerts.delete(rule_id) || return
        resolved = active.resolve
        @alert_history << resolved
        trim_history
        @handlers.each { |handler| spawn { handler.on_alert_resolved(resolved) } }
        resolved
      end
    end
  end
end
