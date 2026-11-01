module JoobQUI::Api::Resources
  # What happens to a workflow over its life beyond start, signal and stop: the chain of runs a continue-as-new makes,
  # replaying a history against the code deployed now, moving an open run onto new code, and validated updates.
  #
  # Replay and migration read the whole history and run the decider over it, so they refuse one over `MAX_REPLAY_EVENTS`
  # events or `MAX_REPLAY_BYTES` (Redis's estimate of the list; the engine refuses it, HistoryTooLarge), and at most
  # `MAX_HEAVY` run at once (429 with `Retry-After` beyond that). The engine's migration replays outside its write and gives
  # up after a few attempts (MigrationConflict, 409). A migration that the
  # replay does not approve is refused; forcing it is admin only, because the run may then fail. An update is a
  # request that waits for its answer: a few may wait at once, and a request that waits longer than it said gets
  # `202` and the update goes on. Payloads (update inputs and results, the events of a divergence) are masked by key
  # like every other workflow payload, and the audit rows hold ids and names, never inputs.
  class WorkflowLifecycle
    include JoobQPro::Workflows
    include ReplayPresentation

    MAX_REPLAY_EVENTS =     20_000
    MAX_RUNS          =        200
    MAX_WAITING       =         16
    MAX_HEAVY         =          2
    MAX_REPLAY_BYTES  =  8_000_000
    RUN_LOOKUPS       =         60 # a client may list chains this often a minute
    DEFAULT_WAIT      = 10_000_i64
    WAIT_RANGE        = 100_i64..30_000_i64

    def initialize(@client : Client, @store : Store, @presenter : WorkflowPresenter, max_waiting : Int32 = MAX_WAITING,
                   @max_events : Int32 = MAX_REPLAY_EVENTS, max_heavy : Int32 = MAX_HEAVY, @max_bytes : Int64 = MAX_REPLAY_BYTES.to_i64,
                   @lookups : LoginThrottle = LoginThrottle.shared("workflow-runs", RUN_LOOKUPS, 1.minute))
      @waiting = Gate.new(max_waiting)
      @heavy = Gate.new(max_heavy)
    end

    def routes(router : Router) : Nil
      router.get("/workflows/:id/runs", summary: "The runs of the continue-as-new chain a run belongs to", returns: OpenApi.of(Views::Runs), errors: [404, 429]) { |req| Endpoint.serve(Endpoints::WorkflowLifecycle::RunsEndpoint.new(self), req) }
      router.post("/workflows/:id/continue-as-new", summary: "Close the open run and start its successor now", returns: OpenApi.of(Views::WorkflowSummary), status: 201, errors: [404, 409],
        description: "Not possible for a finished run, a child, or while activities run. The new run's input is the given one, else the run's current input.",
        body: OpenApi.object({"input" => {description: "Any JSON value"}})) { |req| Endpoint.serve(Endpoints::WorkflowLifecycle::ContinueEndpoint.new(self), req) }
      router.post("/workflows/:id/replay", summary: "Replay a run's history against the definition registered now", returns: OpenApi.of(Views::ReplayView), errors: [404, 422, 429],
        description: "Changes nothing. A divergence is an answer (ok: false), not an error.") { |req| Endpoint.serve(Endpoints::WorkflowLifecycle::ReplayEndpoint.new(self), req) }
      router.post("/workflows/:id/migrate", summary: "Move an open run onto the latest definition after a clean replay", returns: OpenApi.of(Views::MigrationView), errors: [403, 404, 409, 422, 429],
        description: "force needs the admin role. dry_run only replays.",
        body: OpenApi.object({"force" => {type: "boolean"}, "dry_run" => {type: "boolean"}})) { |req| Endpoint.serve(Endpoints::WorkflowLifecycle::MigrateEndpoint.new(self), req) }
      router.post("/workflows/:id/updates/:name", summary: "Send a validated update to a running workflow and wait for its answer", returns: OpenApi.of(Views::UpdateOutcome),
        errors: [404, 422, 429], description: "Answers 200 with the outcome (completed, rejected or failed) or 202 with status accepted when no answer came within timeout_ms. A reused update_id returns the first outcome.",
        body: OpenApi.object({"input" => {description: "Any JSON value"}, "update_id" => {type: "string"},
                              "timeout_ms" => {type: "integer", minimum: WAIT_RANGE.begin, maximum: WAIT_RANGE.end}})) { |req| Endpoint.serve(Endpoints::WorkflowLifecycle::UpdateEndpoint.new(self), req) }
      router.get("/workflows/:id/updates/:update_id", summary: "The recorded outcome of an update", returns: OpenApi.of(Views::UpdateOutcome), errors: [404]) { |req| Endpoint.serve(Endpoints::WorkflowLifecycle::OutcomeEndpoint.new(self), req) }
    end

    # ---- runs -----------------------------------------------------------------------------

    # `client` is who is asking, for the rate limit.
    def runs(id : String, client : String) : Views::Runs
      if wait = @lookups.attempt(Api.client_network(client))
        raise TooManyRequests.new(wait)
      end
      ids = EngineErrors.translate { @client.runs(id) }
      shown = ids.last(MAX_RUNS)
      last = shown.size - 1
      links = shown.each_with_index.compact_map do |run, index|
        state = @store.load(run).try(&.first) || next
        Views::RunLink.new(run, state.run, @presenter.wire(state.status), state.started_at || 0_i64, state.closed_at, index == last)
      end.to_a
      Views::Runs.new(links, ids.size > MAX_RUNS)
    end

    def continue_as_new(id : String, input : JSON::Any?, req : Request) : Views::WorkflowSummary
      input = nil if input && input.raw.nil?
      req.audit("workflow.continue_as_new", Api.clean(id, 200))
      following = EngineErrors.translate { @client.continue_as_new(id, input) }
      raise Conflict.new("Only an open run without activities in flight can continue as new (not a finished run or a child)") unless following

      @presenter.summary(EngineErrors.translate { @client.describe(following) })
    end

    # ---- replay and migration -------------------------------------------------------------

    def replay(id : String, req : Request) : Views::ReplayView
      req.audit("workflow.replay", Api.clean(id, 200))
      @heavy.hold(2) { replayed(id) }
    end

    private def replayed(id : String) : Views::ReplayView
      state = EngineErrors.translate { @client.describe(id) }
      events, bytes = replay_limits
      result = begin
        EngineErrors.translate { @client.replay(id, nil, events, bytes) }
      rescue ex : KeyError
        raise NotFound.new("Workflow #{Api.clean(state.name, 100).inspect} is not registered")
      end
      replay_view(result)
    end

    def migrate(id : String, force : Bool, dry_run : Bool, req : Request) : Views::MigrationView
      raise Forbidden.new("Forcing a migration needs the admin role.", "forbidden_role") if force && !req.principal.role.admin?

      note = req.audit("workflow.migrate", Api.clean(id, 200), force ? "force" : (dry_run ? "dry run" : nil))
      @heavy.hold(2) do
        state = EngineErrors.translate { @client.describe(id) }
        latest = @store.latest_definition(state.name) || raise NotFound.new("Workflow #{Api.clean(state.name, 100).inspect} is not registered")
        if dry_run
          note.detail = "dry run"
          next Views::MigrationView.new(false, state.def_hash, latest.hash_id, replayed(id))
        end

        events, bytes = replay_limits
        result = EngineErrors.translate { @client.migrate(id, nil, force, events, bytes) }
        note.detail = "#{force ? "force, " : ""}#{result.migrated ? "migrated" : "not migrated"}"
        Views::MigrationView.new(result.migrated, result.from, result.to, replay_view(result.replay))
      end
    end

    # The engine refuses a history over the limits before loading it (HistoryTooLarge -> 422 history_too_large).
    private def replay_limits : {Int64, Int64}
      {@max_events.to_i64, @max_bytes}
    end

    # ---- updates --------------------------------------------------------------------------

    # The outcome of the update and the status to answer with: 200, or 202 when no answer came within the time asked.
    def update(id : String, name : String, update_id : String?, input : JSON::Any?, timeout_ms : JSON::Any?, req : Request) : {Views::UpdateOutcome, Int32}
      update_id ||= UUID.random.to_s
      wait = wait_of(timeout_ms)
      note = req.audit("workflow.update", Api.clean("#{id} #{name}", 300), "update_id #{Api.clean(update_id, 64)}")
      @waiting.enter(1)
      begin
        result = EngineErrors.translate { @client.update(id, name, input, update_id: update_id, timeout: wait.milliseconds) }
        note.detail = "update_id #{Api.clean(update_id, 64)}: #{@presenter.wire(result.status)}"
        {@presenter.outcome(result), 200}
      rescue UpdateTimeout
        note.detail = "update_id #{Api.clean(update_id, 64)}: still running"
        {Views::UpdateOutcome.new(update_id, name, "accepted", nil, nil, nil, nil), 202}
      ensure
        @waiting.leave
      end
    end

    def outcome(id : String, update_id : String) : Views::UpdateOutcome
      found = EngineErrors.translate do
        known = @client.update_outcome(id, update_id)
        known || (@client.describe(id).status.continued_as_new? ? @client.update_outcome(@client.current_run(id), update_id) : nil)
      end
      @presenter.outcome(found || raise NotFound.new("Workflow #{Api.clean(id, 200).inspect} has no update #{Api.clean(update_id, 64).inspect}"))
    end

    private def wait_of(value : JSON::Any?) : Int64
      return DEFAULT_WAIT if value.nil? || value.raw.nil?

      ms = value.as_i64? || raise Invalid.new("timeout_ms must be a whole number")
      raise Invalid.new("timeout_ms must be from #{WAIT_RANGE.begin} to #{WAIT_RANGE.end}") unless WAIT_RANGE.includes?(ms)

      ms
    end
  end
end
