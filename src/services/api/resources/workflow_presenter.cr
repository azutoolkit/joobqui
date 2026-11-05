module JoobQUI::Api::Resources
  # Turns an engine `State` (plus the definition it was started with) into the console's wire shapes.
  class WorkflowPresenter
    include JoobQPro::Workflows

    # The questions every run answers (`JoobQPro::Workflows::Query.run`): `state`, `steps` and, with worker build ids, `build`.
    # The library does not export the list, so it is kept here; a definition's own queries are added to it.
    BUILT_IN_QUERIES = ["state", "steps", "build"]

    # `builds` lets a detail say whether the workers of the run's build are there; without it the run's pin is still shown.
    # `blueprints` shows a code-first SDK run with its blueprint's structure instead of the engine's one stand-in step.
    def initialize(@definitions : DefinitionCache, @builds : BuildIds? = nil, @blueprints : SdkBlueprints? = nil)
    end

    def definition(state : State) : Definition?
      @definitions.for(state)
    end

    # What the console shows a run as: the blueprint its SDK worker registered for the run's version, else the definition
    # the run started with.
    def shown(state : State) : Definition?
      definition = @definitions.for(state)
      return definition unless definition && SdkGateway.stand_in?(definition)

      @blueprints.try(&.display(state)) || definition
    end

    def summary(state : State) : Views::WorkflowSummary
      definition = shown(state)
      Views::WorkflowSummary.new(state.workflow_id, state.name, wire(state.status), state.started_at || 0_i64,
        state.closed_at, state.def_hash, state.seq, state.parent_id, definition.try(&.steps.size) || state.steps.size,
        state.steps.values.count(&.terminal?), attributes(state), state.run, root(state), state.continued_from, state.continued_to,
        origin(state), pin(state))
    end

    # The build the run is pinned to (nil: any worker runs it).
    def pin(state : State) : Views::WorkflowBuild?
      set = state.build_set || return
      Views::WorkflowBuild.new(set, state.build_id || set)
    end

    # Whether the workers of the run's build are alive and what waits for them. Two reads of Redis, so only for one run;
    # nil for a run that is not pinned, or when Redis cannot say (the detail is still worth showing).
    private def build_status(state : State) : Views::BuildStatus?
      builds = @builds || return
      return unless state.build_set

      answer = builds.status(state)
      Views::BuildStatus.new(answer["workers"].as_i, answer["backlog"].as_i64, answer["waiting"].as_bool)
    rescue ::Redis::Error
      nil
    end

    # The run's search attributes with the values of secret-looking names masked.
    def attributes(state : State) : Hash(String, JSON::Any)
      attributes(state.search_attributes)
    end

    def attributes(values : Hash(String, JSON::Any)) : Hash(String, JSON::Any)
      return values if values.empty?

      JobPayload.redact(JSON::Any.new(values)).as_h
    end

    private def root(state : State) : String
      state.root_id.empty? ? state.workflow_id : state.root_id
    end

    private def origin(state : State) : Views::WorkflowOrigin?
      fields = state.schedule.try(&.as_h?) || return
      Views::WorkflowOrigin.new(fields["schedule_id"]?.try(&.as_s?), fields["scheduled_at"]?.try(&.as_i64?), fields["trigger"]?.try(&.as_s?))
    end

    def update_view(update : UpdateState) : Views::WorkflowUpdate
      Views::WorkflowUpdate.new(update.id, update.name, wire(update.status), JobPayload.redact(update.input),
        JobPayload.redact(update.result), update.error.try { |e| error(e) }, update.reason,
        update.message.try { |text| JobPayload.redact_text(text) }, update.accepted_at, update.closed_at)
    end

    # What an update answered, for the console.
    def outcome(outcome : UpdateOutcome) : Views::UpdateOutcome
      Views::UpdateOutcome.new(outcome.update_id, outcome.name, wire(outcome.status), outcome.result.try { |r| JobPayload.redact(r) },
        outcome.error.try { |e| error(e) }, outcome.reason, outcome.message.try { |text| JobPayload.redact_text(text) })
    end

    # `live: false` for a state that is no longer in Redis (an archived run): nothing is asked about its build's workers.
    def detail(state : State, live : Bool = true) : Views::WorkflowDetail
      definition = shown(state)
      steps = if definition
                declared_ids = definition.steps.map(&.id)
                # A blueprint stands for the stand-in step: that one is not shown beside the blueprint's own.
                declared_ids << SdkGateway::POLYGLOT_STEP unless definition.steps.any? { |step| step.id == SdkGateway::POLYGLOT_STEP }
                extra = state.steps.compact_map { |id, s| loose_step(id, s) unless declared_ids.includes?(id) }
                definition.steps.map { |step| step_view(step, state) } + extra
              else
                state.steps.map { |id, s| loose_step(id, s) }
              end
      Views::WorkflowDetail.new(state.workflow_id, state.name, wire(state.status), state.started_at || 0_i64,
        state.closed_at, state.def_hash, state.seq, state.parent_id, steps.size, state.steps.values.count(&.terminal?),
        JobPayload.redact(state.input), JobPayload.redact(state.output || JSON::Any.new(nil)), state.failure.try { |f| error(f) },
        state.cancel_requested, state.cancel_trigger, state.compensating && !state.closed?, state.compensation_incomplete, steps,
        state.compensations.map { |id, s| loose_step(id, s, "compensation") },
        (WorkflowPresenter::BUILT_IN_QUERIES + (definition.try(&.queries.keys) || [] of String)).uniq, attributes(state), state.run, root(state),
        state.continued_from, state.continued_to, origin(state), state.updates.values.map { |u| update_view(u) }, state.versions,
        pin(state), live ? build_status(state) : nil, scopes(state, definition))
    end

    # The scopes the definition declares (a run whose definition is unknown shows the ones its history mentions), with what
    # became of each.
    def scopes(state : State, definition : Definition?) : Array(Views::WorkflowScope)
      declared = definition.try(&.scopes) || [] of Scope
      views = declared.map do |scope|
        members = definition.not_nil!.steps.select { |step| step.scope == scope.id }.map(&.id)
        scope_view(scope.id, scope.non_cancellable, scope.timeout_ms, members, state.scopes[scope.id]?)
      end
      known = declared.map(&.id)
      state.scopes.each do |id, current|
        next if known.includes?(id)

        views << scope_view(id, false, nil, state.steps.select { |_, step| step.scope == id }.keys, current)
      end
      views
    end

    private def scope_view(id : String, shielded : Bool, timeout_ms : Int64?, members : Array(String), current : ScopeState?) : Views::WorkflowScope
      return Views::WorkflowScope.new(id, shielded, timeout_ms, "not_started", members, nil, nil, nil, nil, false, nil) unless current

      reason = current.cancel_reason.try { |text| Api.clean(JobPayload.redact_text(text), 500) }
      stopped = current.cancelled_or_cancelling? && !reason.nil?
      failed = current.failed_compensation.try(&.lchop(State::COMPENSATION_PREFIX))
      Views::WorkflowScope.new(id, shielded, timeout_ms, wire(current.status), members, current.started_at, current.closed_at, reason,
        stopped ? current.cancel_trigger : nil, current.compensation_incomplete, failed.try { |text| Api.clean(text, 200) })
    end

    private def step_view(step : Step, state : State) : Views::Step
      current = state.step(step.id)
      compensated = state.compensations["#{State::COMPENSATION_PREFIX}#{step.id}"]?.try(&.status.completed?) || false
      Views::Step.new(step.id, wire(step.kind), wire(current.status), step.depends_on, current.attempt,
        step.activity || current.activity, step.signal || current.signal, current.child_id, JobPayload.redact(current.input),
        JobPayload.redact(current.output), current.error.try { |e| error(e) }, current.started_at, current.closed_at, compensated,
        step.retry.max_attempts, step.scope)
    end

    # A step the definition no longer describes (or a compensation): shown from what the history recorded.
    private def loose_step(id : String, current : StepState, kind : String = "activity") : Views::Step
      Views::Step.new(id, current.kind || kind, wire(current.status), [] of String, current.attempt, current.activity,
        current.signal, current.child_id, JobPayload.redact(current.input), JobPayload.redact(current.output), current.error.try { |e| error(e) },
        current.started_at, current.closed_at, false, 1, current.scope)
    end

    def error(raw : JSON::Any) : Views::StepError
      hash = raw.as_h?
      return Views::StepError.new("error", JobPayload.redact_text(raw.to_s), false) unless hash

      frames = hash["stack_frames"]?.try(&.as_a?).try do |arr|
        arr.compact_map do |item|
          fh = item.as_h? || next
          file = fh["file"]?.try(&.as_s?) || next
          line = fh["line"]?.try(&.as_i?) || 0
          func = fh["function"]?.try(&.as_s?) || "<anonymous>"
          Views::PolyglotFrame.new(Api.clean(file, 300), line, Api.clean(func, 200))
        end
      end
      sdk_lang = hash["sdk_language"]?.try(&.as_s?).try { |l| Api.clean(l, 32) }
      raw_trace = hash["raw_stacktrace"]?.try(&.as_s?).try { |t| JobPayload.redact_text(Api.clean(t, 4_000)) }
      Views::StepError.new(
        hash["type"]?.try(&.as_s?) || "error",
        JobPayload.redact_text(hash["message"]?.try(&.as_s?) || raw.to_s),
        hash["retryable"]?.try(&.as_bool?) || false,
        sdk_lang,
        frames,
        raw_trace
      )
    end

    def wire(value : Enum) : String
      value.to_s.underscore
    end
  end
end
