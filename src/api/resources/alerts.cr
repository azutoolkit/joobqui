module JoobQUI::Api::Resources
  # `JoobQPro::Alerting` through the API: its rules and alerts, and acknowledging an alert. Operators change things.
  #
  # The alert manager keeps its rules and alerts in the memory of the process, evaluates them every 30 seconds against the
  # metrics workers write to Redis, and forgets them on restart. So that rules made here survive a restart, they are also
  # written to Redis and put back when the server starts; the library's own default rules are not (they come back as the
  # library defines them). Alert state (what is firing, what was acknowledged) is not kept.
  class Alerts
    RULES_KEY = "joobqui:alerts:rules"
    MAX_RULES = 200
    MAX_AGE   = 1.day

    # The numbers the workers publish and the percentiles the tracker adds; an unknown name would never fire.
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
      "wait_time_p50"             => "Wait time p50 (s)",
      "wait_time_p95"             => "Wait time p95 (s)",
      "wait_time_p99"             => "Wait time p99 (s)",
      "execution_time_p50"        => "Execution time p50 (s)",
      "execution_time_p95"        => "Execution time p95 (s)",
      "execution_time_p99"        => "Execution time p99 (s)",
    }
    OPERATORS = {
      "greater_than" => ">", "greater_than_or_equal" => ">=", "less_than" => "<", "less_than_or_equal" => "<=",
      "equal" => "==", "not_equal" => "!=",
    }

    def initialize(@manager : JoobQPro::Alerting::AlertManager, @redis : Redis::PooledClient)
      @custom = Set(String).new
    end

    def routes(router : Router) : Nil
      router.get("/alerts") { |_| overview }
      router.get("/alerts/active") { |_| Response.ok(Views::Items(Views::Alert).new(@manager.active_alerts.map { |a| Views::Alert.from(a) })) }
      router.get("/alerts/history") { |req| history(req) }
      router.get("/alerts/options") { |_| options }
      router.get("/alerts/rules") { |_| Response.ok(Views::Items(Views::AlertRule).new(@manager.rules.map { |r| view(r) })) }
      router.post("/alerts/rules") { |req| create(req) }
      router.put("/alerts/rules/:id") { |req| toggle(req) }
      router.delete("/alerts/rules/:id") { |req| delete(req) }
      router.post("/alerts/:id/acknowledge") { |req| acknowledge(req) }
    end

    # Puts back the rules made through the API. Called once, when the server starts.
    def restore : Nil
      @redis.hgetall(RULES_KEY).each do |id, json|
        rule = JoobQPro::Alerting::AlertRule.from_json(json)
        @manager.add_rule(rule)
        @custom << id
      rescue JSON::ParseException | JSON::SerializableError
        ::Log.for("joobqui.api").warn { "Skipped a stored alert rule that cannot be read: #{id}" }
      end
    rescue ex : Redis::Error
      ::Log.for("joobqui.api").warn(exception: ex) { "Could not load the stored alert rules" }
    end

    private def overview : Response
      Response.ok(Views::AlertOverview.new(
        Views::AlertSummary.from(@manager.summary),
        @manager.active_alerts.map { |a| Views::Alert.from(a) },
        @manager.pending_alerts_info.map { |p| Views::PendingAlert.from(p) },
        recent(50)))
    end

    private def history(req : Request) : Response
      Response.ok(Views::Items(Views::Alert).new(recent(req.int("limit", 50, 200))))
    end

    private def recent(limit : Int32) : Array(Views::Alert)
      @manager.alert_history(limit).reverse.map { |a| Views::Alert.from(a) }
    end

    private def options : Response
      Response.ok(Views::AlertOptions.new(
        METRICS.map { |id, label| Views::Option.new(id, label) },
        OPERATORS.map { |id, label| Views::Option.new(id, label) },
        JoobQPro::Alerting::AlertSeverity.values.map { |s| Views::Option.new(s.to_s.underscore, s.to_s) }))
    end

    private def create(req : Request) : Response
      raise Conflict.new("There are already #{MAX_RULES} rules; delete some first.") if @manager.rules.size >= MAX_RULES

      body = req.object
      raise Invalid.new("Rules apply to the whole system: the alert manager reads one set of metrics, so a queue cannot be named.") if body["queue"]?.try { |q| !q.raw.nil? }

      name = req.string("name")
      raise Invalid.new("name must be at most 120 characters") if name.size > 120

      metric = req.string("metric")
      raise Invalid.new("metric must be one of: #{METRICS.keys.join(", ")}") unless METRICS.has_key?(metric)

      operator = JoobQPro::Alerting::AlertOperator.parse?(req.string("operator")) || raise Invalid.new("operator must be one of: #{OPERATORS.keys.join(", ")}")
      severity = JoobQPro::Alerting::AlertSeverity.parse?(req.optional_string("severity") || "warning") || raise Invalid.new("severity must be info, warning, error or critical")
      threshold = number(body["threshold"]?) || raise Invalid.new("threshold must be a number")
      seconds = body["duration_seconds"]?.try(&.as_i64?) || 0_i64
      raise Invalid.new("duration_seconds must be between 0 and #{MAX_AGE.total_seconds.to_i}") unless 0 <= seconds <= MAX_AGE.total_seconds
      description = req.optional_string("description") || ""
      raise Invalid.new("description must be at most 500 characters") if description.size > 500

      rule = JoobQPro::Alerting::AlertRule.new(name: name.strip, metric: metric, operator: operator, threshold: threshold,
        duration: seconds.seconds, severity: severity, description: description)
      @manager.add_rule(rule)
      remember(rule)
      Response.created(view(rule))
    end

    private def toggle(req : Request) : Response
      rule = find_rule(req)
      enabled = req.object["enabled"]?.try(&.as_bool?)
      raise Invalid.new("enabled must be true or false") if enabled.nil?

      @manager.set_rule_enabled(rule.id, enabled)
      updated = @manager.get_rule(rule.id) || raise NotFound.new("No such rule")
      remember(updated) if @custom.includes?(updated.id)
      Response.ok(view(updated))
    end

    private def delete(req : Request) : Response
      rule = find_rule(req)
      @manager.remove_rule(rule.id)
      @custom.delete(rule.id)
      @redis.hdel(RULES_KEY, rule.id)
      Response.no_content
    end

    private def acknowledge(req : Request) : Response
      alert = @manager.acknowledge_alert(req.params["id"], req.principal.name) || raise NotFound.new("No such active alert")
      Response.ok(Views::Alert.from(alert))
    end

    private def find_rule(req : Request) : JoobQPro::Alerting::AlertRule
      @manager.get_rule(req.params["id"]) || raise NotFound.new("No such rule")
    end

    private def remember(rule : JoobQPro::Alerting::AlertRule) : Nil
      @custom << rule.id
      @redis.hset(RULES_KEY, rule.id, rule.to_json)
    end

    private def view(rule : JoobQPro::Alerting::AlertRule) : Views::AlertRule
      Views::AlertRule.from(rule, builtin: !@custom.includes?(rule.id))
    end

    private def number(value : JSON::Any?) : Float64?
      number = value.try { |v| v.as_f? || v.as_i64?.try(&.to_f) }
      number if number && number.finite?
    end
  end
end
