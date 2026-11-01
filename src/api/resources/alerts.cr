module JoobQUI::Api::Resources
  # `JoobQPro::Alerting` through the API: its rules and alerts, and acknowledging an alert. Operators change things.
  #
  # The alert manager keeps its rules and alerts in the memory of the process, evaluates them every 30 seconds against the
  # metrics workers write to Redis, and forgets them on restart. So that rules made here survive a restart and reach the
  # other instances, they are also written to Redis (`RULES_KEY`); every instance reads them back when it starts and then
  # every `RELOAD_EVERY`, adding, replacing and removing rules to match. An instance therefore keeps firing a rule that
  # was deleted or switched off elsewhere for at most that long.
  #
  # What stays per instance: the library's own default rules (random ids at every boot, so they cannot be shared; toggling
  # or deleting one lasts until that instance restarts), and alert state. Each instance evaluates the metrics itself and
  # gives the alerts it raises its own ids, so what is firing, and who acknowledged it, lives in the instance that raised
  # it; an acknowledgement sent to another instance answers 404. Run one instance, or send console traffic to one, if
  # that matters.
  class Alerts
    RULES_KEY    = "joobqui:alerts:rules"
    MAX_RULES    = 200
    MAX_AGE      = 1.day
    RELOAD_EVERY = 10.seconds

    # The numbers the workers publish to Redis. (The wait and execution percentiles are left out: the tracker that holds them
    # lives in the worker processes, so here they would always read zero.) An unknown name would never fire.
    METRICS = {
      "error_rate_trend"          => "Error rate (%)",
      "failed_job_rate"           => "Failed job rate (%)",
      "worker_utilization"        => "Worker utilization (%)",
      "current_size"              => "Jobs waiting",
      "running_workers"           => "Running workers",
      "completed"                 => "Jobs completed",
      "retried"                   => "Jobs retried",
      "dead"                      => "Jobs dead",
      "jobs_completed_per_second" => "Throughput (jobs/s)",
      "errors_per_second"         => "Errors per second",
      "enqueued_per_second"       => "Enqueued per second",
      "queue_reduction_rate"      => "Queue reduction rate",
      "average_jobs_in_flight"    => "Jobs in flight",
      "job_wait_time"             => "Wait time (s)",
      "job_execution_time"        => "Execution time (s)",
    }
    OPERATORS = {
      "greater_than" => ">", "greater_than_or_equal" => ">=", "less_than" => "<", "less_than_or_equal" => "<=",
      "equal" => "==", "not_equal" => "!=",
    }

    def initialize(@manager : JoobQPro::Alerting::AlertManager, @redis : ::Redis::PooledClient)
      @custom = Set(String).new
      @lock = Sync::Mutex.new
    end

    def routes(router : Router) : Nil
      router.get("/alerts", summary: "Alert overview: active alerts, rules and recent history") { |req| Endpoint.serve(Endpoints::Alerts::OverviewEndpoint.new(self), req) }
      router.get("/alerts/active", summary: "List the alerts firing now") { |req| Endpoint.serve(Endpoints::Alerts::ActiveEndpoint.new(self), req) }
      router.get("/alerts/history", summary: "Page through past alerts") { |req| Endpoint.serve(Endpoints::Alerts::HistoryEndpoint.new(self), req) }
      router.get("/alerts/options", summary: "What alert rules can watch and notify") { |req| Endpoint.serve(Endpoints::Alerts::OptionsEndpoint.new(self), req) }
      router.get("/alerts/rules", summary: "List the alert rules") { |req| Endpoint.serve(Endpoints::Alerts::RulesEndpoint.new(self), req) }
      router.post("/alerts/rules", summary: "Create an alert rule") { |req| Endpoint.serve(Endpoints::Alerts::CreateEndpoint.new(self), req) }
      router.put("/alerts/rules/:id", summary: "Enable or disable an alert rule") { |req| Endpoint.serve(Endpoints::Alerts::ToggleEndpoint.new(self), req) }
      router.delete("/alerts/rules/:id", summary: "Delete an alert rule") { |req| Endpoint.serve(Endpoints::Alerts::DeleteEndpoint.new(self), req) }
      router.post("/alerts/:id/acknowledge", summary: "Acknowledge an alert") { |req| Endpoint.serve(Endpoints::Alerts::AcknowledgeEndpoint.new(self), req) }
    end

    # Makes this instance's rules match the ones stored in Redis: adds and replaces what is there, drops what was deleted
    # elsewhere. Called at start and every `RELOAD_EVERY`. The rules the library defines itself are never touched.
    def sync : Nil
      stored = stored_rules # read before the lock; what changed in between is re-checked below
      @lock.synchronize do
        stored.each do |id, rule|
          current = @manager.get_rule(id)
          next if current && same?(current, rule)
          next unless @redis.hexists(RULES_KEY, id) == 1 # deleted since it was read

          apply(rule)
          @custom << id
        end
        (@custom.to_a - stored.keys).each do |id|
          next if @redis.hexists(RULES_KEY, id) == 1 # made since it was read

          @manager.retire_rule(id)
          @manager.remove_rule(id)
          @custom.delete(id)
        end
      end
    rescue ex : ::Redis::Error
      ::Log.for("joobqui.api").warn(exception: ex) { "Could not load the stored alert rules" }
    end

    # Keeps `sync` going in the background.
    def watch : Nil
      spawn(name: "alert-rules-sync") do
        loop do
          sleep RELOAD_EVERY
          sync
        rescue ex
          ::Log.for("joobqui.api").warn(exception: ex) { "Alert rule sync failed" }
        end
      end
    end

    def overview : Views::AlertOverview
      Views::AlertOverview.new(
        Views::AlertSummary.from(@manager.summary),
        active,
        @manager.pending_alerts_info.map { |p| Views::PendingAlert.from(p) },
        recent(50))
    end

    def active : Array(Views::Alert)
      @manager.active_alerts.map { |a| Views::Alert.from(a) }
    end

    def recent(limit : Int32) : Array(Views::Alert)
      @manager.alert_history(limit).reverse.map { |a| Views::Alert.from(a) }
    end

    def options : Views::AlertOptions
      Views::AlertOptions.new(
        METRICS.map { |id, label| Views::Option.new(id, label) },
        OPERATORS.map { |id, label| Views::Option.new(id, label) },
        JoobQPro::Alerting::AlertSeverity.values.map { |s| Views::Option.new(s.to_s.underscore, s.to_s) })
    end

    def rules : Array(Views::AlertRule)
      @manager.rules.map { |r| view(r) }
    end

    # Refuses a new rule when the limit is reached.
    def room! : Nil
      raise Conflict.new("There are already #{MAX_RULES} rules; delete some first.") if @manager.rules.size >= MAX_RULES
    end

    def create(req : Request, body : Hash(String, JSON::Any)) : Views::AlertRule
      req.audit("alert.rule.create", Api.clean(body["name"]?.try(&.as_s?) || "", 120), body["metric"]?.try(&.as_s?).try { |m| Api.clean(m, 60) })
      raise Invalid.new("Rules apply to the whole system: the alert manager reads one set of metrics, so a queue cannot be named.") if body["queue"]?.try { |q| !q.raw.nil? }

      name = plain(string(body, "name"), "name")
      raise Invalid.new("name must be at most 120 characters") if name.size > 120

      metric = string(body, "metric")
      raise Invalid.new("metric must be one of: #{METRICS.keys.join(", ")}") unless METRICS.has_key?(metric)

      operator = JoobQPro::Alerting::AlertOperator.parse?(string(body, "operator")) || raise Invalid.new("operator must be one of: #{OPERATORS.keys.join(", ")}")
      severity = JoobQPro::Alerting::AlertSeverity.parse?(body["severity"]?.try(&.as_s?).presence || "warning") || raise Invalid.new("severity must be info, warning, error or critical")
      threshold = number(body["threshold"]?) || raise Invalid.new("threshold must be a number")
      seconds = duration(body["duration_seconds"]?)
      description = plain(body["description"]?.try(&.as_s?).presence || "", "description")
      raise Invalid.new("description must be at most 500 characters") if description.size > 500

      rule = JoobQPro::Alerting::AlertRule.new(name: name.strip, metric: metric, operator: operator, threshold: threshold,
        duration: seconds.seconds, severity: severity, description: description)
      @lock.synchronize do
        @redis.hset(RULES_KEY, rule.id, rule.to_json)
        @custom << rule.id
        @manager.add_rule(rule)
      end
      view(rule)
    end

    def find_rule(id : String) : JoobQPro::Alerting::AlertRule
      @manager.get_rule(id) || raise NotFound.new("No such rule")
    end

    def toggle(req : Request, rule : JoobQPro::Alerting::AlertRule, enabled : Bool?) : Views::AlertRule
      req.audit(enabled == false ? "alert.rule.disable" : "alert.rule.enable", Api.clean(rule.name, 120))
      raise Invalid.new("enabled must be true or false") if enabled.nil?

      changed = JoobQPro::Alerting::AlertRule.new(id: rule.id, name: rule.name, description: rule.description, metric: rule.metric,
        operator: rule.operator, threshold: rule.threshold, duration: rule.duration, severity: rule.severity, queue: rule.queue,
        enabled: enabled, created_at: rule.created_at, labels: rule.labels)
      @lock.synchronize do
        @redis.hset(RULES_KEY, rule.id, changed.to_json) if @custom.includes?(rule.id) # shared state first
        # A rule that is switched off must not leave its alert standing (the library would): resolve it, then replace the rule.
        @manager.retire_rule(rule.id) unless enabled
        @manager.add_rule(changed)
      end
      view(changed)
    end

    def delete(req : Request, rule : JoobQPro::Alerting::AlertRule) : Nil
      req.audit("alert.rule.delete", Api.clean(rule.name, 120), @manager.active_alerts.any? { |a| a.rule_id == rule.id } ? "was firing" : nil)
      @lock.synchronize do
        @redis.hdel(RULES_KEY, rule.id) if @custom.includes?(rule.id)
        @manager.retire_rule(rule.id) # a firing alert is resolved (and announced) rather than dropped
        @manager.remove_rule(rule.id)
        @custom.delete(rule.id)
      end
    end

    def acknowledge(req : Request, id : String) : Views::Alert
      req.audit("alert.acknowledge", Api.clean(@manager.active_alerts.find { |a| a.id == id }.try(&.rule_name) || id, 120))
      alert = @manager.acknowledge_alert(id, req.principal.name) || raise NotFound.new("No such active alert")
      Views::Alert.from(alert)
    end

    private def string(body : Hash(String, JSON::Any), field : String) : String
      body[field]?.try(&.as_s?).presence || raise Invalid.new("#{field} is required")
    end

    private def view(rule : JoobQPro::Alerting::AlertRule) : Views::AlertRule
      Views::AlertRule.from(rule, builtin: @lock.synchronize { !@custom.includes?(rule.id) })
    end

    private def stored_rules : Hash(String, JoobQPro::Alerting::AlertRule)
      rules = {} of String => JoobQPro::Alerting::AlertRule
      @redis.hgetall(RULES_KEY).each do |id, json|
        rules[id] = JoobQPro::Alerting::AlertRule.from_json(json)
      rescue JSON::ParseException | JSON::SerializableError
        ::Log.for("joobqui.api").warn { "Skipped a stored alert rule that cannot be read: #{id}" }
      end
      rules
    end

    private def same?(a : JoobQPro::Alerting::AlertRule, b : JoobQPro::Alerting::AlertRule) : Bool
      a.name == b.name && a.enabled == b.enabled && a.metric == b.metric && a.operator == b.operator && a.threshold == b.threshold &&
        a.duration == b.duration && a.severity == b.severity && a.description == b.description
    end

    # Puts a stored rule in force. A rule that is now off loses its standing alert (see `toggle`).
    private def apply(rule : JoobQPro::Alerting::AlertRule) : Nil
      @manager.retire_rule(rule.id) if @manager.get_rule(rule.id) && !rule.enabled
      @manager.add_rule(rule)
    end

    private def plain(text : String, field : String) : String
      raise Invalid.new("#{field} must not contain control characters, line breaks or invisible characters") if text.matches?(Api::INVISIBLE)

      text
    end

    # A whole number of seconds; anything else that is present is refused rather than read as zero.
    private def duration(value : JSON::Any?) : Int64
      return 0_i64 if value.nil? || value.raw.nil?

      seconds = value.as_i64? || raise Invalid.new("duration_seconds must be a whole number")
      raise Invalid.new("duration_seconds must be between 0 and #{MAX_AGE.total_seconds.to_i}") unless 0 <= seconds <= MAX_AGE.total_seconds
      seconds
    end

    private def number(value : JSON::Any?) : Float64?
      number = value.try { |v| v.as_f? || v.as_i64?.try(&.to_f) }
      number if number && number.finite?
    end
  end
end
