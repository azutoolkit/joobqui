module JoobQUI::Api::Resources
  # What happens to a workflow over its life beyond start, signal and stop: the chain of runs a continue-as-new makes,
  # replaying a history against the code deployed now, moving an open run onto new code, and validated updates.
  #
  # Replay and migration read the whole history and run the decider over it, so they refuse one over `MAX_REPLAY_EVENTS`
  # events or `MAX_REPLAY_BYTES` (Redis's estimate of the list), and at most `MAX_HEAVY` run at once (429 with
  # `Retry-After` beyond that). A migration replays once per attempt and writes only if the history is still the one it
  # replayed; after `MIGRATE_TRIES` attempts it gives up with 409, so a busy run cannot make it loop. A migration that the
  # replay does not approve is refused; forcing it is admin only, because the run may then fail. An update is a
  # request that waits for its answer: a few may wait at once, and a request that waits longer than it said gets
  # `202` and the update goes on. Payloads (update inputs and results, the events of a divergence) are masked by key
  # like every other workflow payload, and the audit rows hold ids and names, never inputs.
  class WorkflowLifecycle
    include JoobQPro::Workflows

    MAX_REPLAY_EVENTS =     20_000
    MAX_RUNS          =        200
    MAX_WAITING       =         16
    MAX_HEAVY         =          2
    MAX_REPLAY_BYTES  =  8_000_000
    MIGRATE_TRIES     =          3
    RUN_LOOKUPS       =         60 # a client may list chains this often a minute
    DEFAULT_WAIT      = 10_000_i64
    WAIT_RANGE        = 100_i64..30_000_i64

    # A counter of things in progress, with a ceiling.
    private class Gate
      def initialize(@max : Int32)
        @count = 0
        @lock = Sync::Mutex.new
      end

      def enter(retry_after : Int32) : Nil
        @lock.synchronize do
          raise TooManyRequests.new(retry_after) if @count >= @max

          @count += 1
        end
      end

      def leave : Nil
        @lock.synchronize { @count -= 1 }
      end

      def hold(retry_after : Int32, & : -> T) : T forall T
        enter(retry_after)
        begin
          yield
        ensure
          leave
        end
      end
    end

    def initialize(@client : Client, @store : Store, @presenter : WorkflowPresenter, max_waiting : Int32 = MAX_WAITING,
                   @max_events : Int32 = MAX_REPLAY_EVENTS, max_heavy : Int32 = MAX_HEAVY, @max_bytes : Int64 = MAX_REPLAY_BYTES.to_i64,
                   @lookups : LoginThrottle = LoginThrottle.shared("workflow-runs", RUN_LOOKUPS, 1.minute))
      @waiting = Gate.new(max_waiting)
      @heavy = Gate.new(max_heavy)
    end

    def routes(router : Router) : Nil
      router.get("/workflows/:id/runs", summary: "The runs of the continue-as-new chain a run belongs to", returns: OpenApi.of(Views::Runs), errors: [404, 429]) { |req| runs(req) }
      router.post("/workflows/:id/continue-as-new", summary: "Close the open run and start its successor now", returns: OpenApi.of(Views::WorkflowSummary), status: 201, errors: [404, 409],
        description: "Not possible for a finished run, a child, or while activities run. The new run's input is the given one, else the run's current input.",
        body: OpenApi.object({"input" => {description: "Any JSON value"}})) { |req| continue_as_new(req) }
      router.post("/workflows/:id/replay", summary: "Replay a run's history against the definition registered now", returns: OpenApi.of(Views::ReplayView), errors: [404, 422, 429],
        description: "Changes nothing. A divergence is an answer (ok: false), not an error.") { |req| replay(req) }
      router.post("/workflows/:id/migrate", summary: "Move an open run onto the latest definition after a clean replay", returns: OpenApi.of(Views::MigrationView), errors: [403, 404, 409, 422, 429],
        description: "force needs the admin role. dry_run only replays.",
        body: OpenApi.object({"force" => {type: "boolean"}, "dry_run" => {type: "boolean"}})) { |req| migrate(req) }
      router.post("/workflows/:id/updates/:name", summary: "Send a validated update to a running workflow and wait for its answer", returns: OpenApi.of(Views::UpdateOutcome),
        errors: [404, 422, 429], description: "Answers 200 with the outcome (completed, rejected or failed) or 202 with status accepted when no answer came within timeout_ms. A reused update_id returns the first outcome.",
        body: OpenApi.object({"input" => {description: "Any JSON value"}, "update_id" => {type: "string"},
                              "timeout_ms" => {type: "integer", minimum: WAIT_RANGE.begin, maximum: WAIT_RANGE.end}})) { |req| update(req) }
      router.get("/workflows/:id/updates/:update_id", summary: "The recorded outcome of an update", returns: OpenApi.of(Views::UpdateOutcome), errors: [404]) { |req| outcome(req) }
    end

    # ---- runs -----------------------------------------------------------------------------

    private def runs(req : Request) : Response
      if wait = @lookups.attempt(Api.client_network(req.client))
        raise TooManyRequests.new(wait)
      end
      id = req.params["id"]
      ids = EngineErrors.translate { @client.runs(id) }
      shown = ids.last(MAX_RUNS)
      last = shown.size - 1
      links = shown.each_with_index.compact_map do |run, index|
        state = @store.load(run).try(&.first) || next
        Views::RunLink.new(run, state.run, @presenter.wire(state.status), state.started_at || 0_i64, state.closed_at, index == last)
      end.to_a
      Response.ok(Views::Runs.new(links, ids.size > MAX_RUNS))
    end

    private def continue_as_new(req : Request) : Response
      id = req.params["id"]
      input = req.object["input"]?
      input = nil if input && input.raw.nil?
      req.audit("workflow.continue_as_new", Api.clean(id, 200))
      following = EngineErrors.translate { @client.continue_as_new(id, input) }
      raise Conflict.new("Only an open run without activities in flight can continue as new (not a finished run or a child)") unless following

      Response.created(@presenter.summary(EngineErrors.translate { @client.describe(following) }))
    end

    # ---- replay and migration -------------------------------------------------------------

    private def replay(req : Request) : Response
      id = req.params["id"]
      req.audit("workflow.replay", Api.clean(id, 200))
      @heavy.hold(2) { Response.ok(replayed(id)) }
    end

    private def replayed(id : String) : Views::ReplayView
      state = EngineErrors.translate { @client.describe(id) }
      refuse_long(state)
      result = begin
        @client.replay(id)
      rescue ex : KeyError
        raise NotFound.new("Workflow #{Api.clean(state.name, 100).inspect} is not registered")
      end
      replay_view(result)
    end

    private def migrate(req : Request) : Response
      id = req.params["id"]
      body = req.object
      force = flag(body, "force")
      dry_run = flag(body, "dry_run")
      raise Forbidden.new("Forcing a migration needs the admin role.", "forbidden_role") if force && !req.principal.role.admin?

      note = req.audit("workflow.migrate", Api.clean(id, 200), force ? "force" : (dry_run ? "dry run" : nil))
      @heavy.hold(2) do
        state = EngineErrors.translate { @client.describe(id) }
        refuse_long(state)
        latest = @store.latest_definition(state.name) || raise NotFound.new("Workflow #{Api.clean(state.name, 100).inspect} is not registered")
        if dry_run
          note.detail = "dry run"
          next Response.ok(Views::MigrationView.new(false, state.def_hash, latest.hash_id, replayed(id)))
        end

        result = EngineErrors.translate { migrate_run(id, force) }
        note.detail = "#{force ? "force, " : ""}#{result.migrated ? "migrated" : "not migrated"}"
        Response.ok(Views::MigrationView.new(result.migrated, result.from, result.to, replay_view(result.replay)))
      end
    end

    # The engine's `Client#migrate` replays inside its retry loop (up to 60 times under contention). This replays once per
    # attempt, outside any write, and moves the run only if its history is still exactly the one that was replayed.
    private def migrate_run(id : String, force : Bool) : Migration
      MIGRATE_TRIES.times do
        state, seq = @store.load(id) || raise WorkflowNotFound.new(id)
        refuse_long(state)
        target = @store.latest_definition(state.name) || raise KeyError.new("workflow #{state.name} is not registered")
        events = @store.events(id, 0, Int32::MAX)
        next if events.size.to_i64 != seq # the run moved on while it was read

        replayed = JoobQPro::Workflows.replay(events, target)
        from = state.def_hash
        return Migration.new(replayed, false, from, target.hash_id) if state.closed? || from == target.hash_id || (!replayed.ok? && !force)

        applied = false
        @store.modify(id) do |current, current_seq|
          next if current_seq != seq || current.closed?

          applied = true
          Store::Change.new([HistoryEvent.build(EventType::DefinitionChanged, def_hash: target.hash_id, previous: from)])
        end
        return Migration.new(replayed, true, from, target.hash_id) if applied
      end
      raise Conflict.new("The run kept changing while it was replayed; try again")
    end

    private def refuse_long(state : State) : Nil
      raise Invalid.new("The history has #{state.seq} events; replay and migration take at most #{@max_events}") if state.seq > @max_events

      bytes = history_bytes(state.workflow_id)
      raise Invalid.new("The history takes about #{bytes} bytes; replay and migration take at most #{@max_bytes}") if bytes > @max_bytes
    end

    # Redis's estimate of the history list (`MEMORY USAGE`, sampled): cheap, and enough to refuse the very large.
    private def history_bytes(id : String) : Int64
      @store.redis.command(["MEMORY", "USAGE", @store.key("hist", id)]).as?(Int64) || 0_i64
    rescue Redis::Error
      0_i64
    end

    private def replay_view(result : ReplayResult) : Views::ReplayView
      divergence = result.divergence.try do |d|
        Views::ReplayDivergence.new(d.index, d.seq, d.kind.to_s.underscore, reason_of(d), masked(d.recorded), masked(d.expected))
      end
      Views::ReplayView.new(result.ok?, result.events, @presenter.wire(result.status), divergence)
    end

    # The library describes a mismatch with the first 120 characters of each event's data, which can end in the middle of a
    # secret. That wording is not passed on: it is rebuilt from the two events' types and steps, and the data is in
    # `recorded` and `expected`, masked by key. The other reasons name steps, workflows and update reasons only.
    private def reason_of(d : Divergence) : String
      text = if (d.kind.mismatch? && d.reason.starts_with?("history has ")) || d.kind.unexpected?
               head = d.recorded.try { |e| label(e) } || "an event"
               tail = d.expected.try { |e| "decides #{label(e)}" } || "decides nothing at this point"
               same = d.recorded && d.expected && head == label(d.expected.not_nil!)
               "history has #{head} but the code #{tail}#{same ? ", with other content" : ""}"
             else
               d.reason
             end
      Api.clean(JobPayload.redact_text(text), 300)
    end

    private def label(event : HistoryEvent) : String
      step = event.step_id.try { |id| "(#{id}#{event.attempt.try { |n| "##{n}" }})" }
      "#{event.type.to_s.underscore}#{step}"
    end

    private def masked(event : HistoryEvent?) : HistoryEvent?
      event.try { |e| HistoryEvent.new(e.type, JobPayload.redact(e.data), e.step_id, e.attempt, e.ts, e.seq) }
    end

    # ---- updates --------------------------------------------------------------------------

    private def update(req : Request) : Response
      id, name = req.params["id"], req.params["name"]
      body = req.object
      update_id = req.optional_string("update_id") || UUID.random.to_s
      wait = wait_of(body["timeout_ms"]?)
      note = req.audit("workflow.update", Api.clean("#{id} #{name}", 300), "update_id #{Api.clean(update_id, 64)}")
      @waiting.enter(1)
      begin
        result = EngineErrors.translate { @client.update(id, name, body["input"]?, update_id: update_id, timeout: wait.milliseconds) }
        note.detail = "update_id #{Api.clean(update_id, 64)}: #{@presenter.wire(result.status)}"
        Response.ok(@presenter.outcome(result))
      rescue UpdateTimeout
        note.detail = "update_id #{Api.clean(update_id, 64)}: still running"
        Response.new(202, Views::UpdateOutcome.new(update_id, name, "accepted", nil, nil, nil, nil).to_json)
      ensure
        @waiting.leave
      end
    end

    private def outcome(req : Request) : Response
      id, update_id = req.params["id"], req.params["update_id"]
      found = EngineErrors.translate do
        known = @client.update_outcome(id, update_id)
        known || (@client.describe(id).status.continued_as_new? ? @client.update_outcome(@client.current_run(id), update_id) : nil)
      end
      Response.ok(@presenter.outcome(found || raise NotFound.new("Workflow #{Api.clean(id, 200).inspect} has no update #{Api.clean(update_id, 64).inspect}")))
    end

    private def wait_of(value : JSON::Any?) : Int64
      return DEFAULT_WAIT if value.nil? || value.raw.nil?

      ms = value.as_i64? || raise Invalid.new("timeout_ms must be a whole number")
      raise Invalid.new("timeout_ms must be from #{WAIT_RANGE.begin} to #{WAIT_RANGE.end}") unless WAIT_RANGE.includes?(ms)

      ms
    end

    private def flag(body : Hash(String, JSON::Any), key : String) : Bool
      value = body[key]?
      return false if value.nil? || value.raw.nil?

      value.as_bool? || raise Invalid.new("#{key} must be true or false")
    end
  end
end
