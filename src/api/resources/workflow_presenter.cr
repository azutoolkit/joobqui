module JoobQUI::Api::Resources
  # Turns an engine `State` (plus the definition it was started with) into the console's wire shapes.
  class WorkflowPresenter
    include JoobQPro::Workflows

    # The questions every run answers (`JoobQPro::Workflows::Query.run`): `state`, `steps` and, with worker build ids, `build`.
    # The library does not export the list, so it is kept here; a definition's own queries are added to it.
    BUILT_IN_QUERIES = ["state", "steps", "build"]

    def initialize(@definitions : DefinitionCache)
    end

    def definition(state : State) : Definition?
      @definitions.for(state)
    end

    def summary(state : State) : Views::WorkflowSummary
      definition = @definitions.for(state)
      Views::WorkflowSummary.new(state.workflow_id, state.name, wire(state.status), state.started_at || 0_i64,
        state.closed_at, state.def_hash, state.seq, state.parent_id, definition.try(&.steps.size) || state.steps.size,
        state.steps.values.count(&.terminal?), attributes(state), state.run, root(state), state.continued_from, state.continued_to,
        origin(state))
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

    def detail(state : State) : Views::WorkflowDetail
      definition = @definitions.for(state)
      steps = definition ? definition.steps.map { |step| step_view(step, state) } : state.steps.map { |id, s| loose_step(id, s) }
      Views::WorkflowDetail.new(state.workflow_id, state.name, wire(state.status), state.started_at || 0_i64,
        state.closed_at, state.def_hash, state.seq, state.parent_id, steps.size, state.steps.values.count(&.terminal?),
        JobPayload.redact(state.input), JobPayload.redact(state.output || JSON::Any.new(nil)), state.failure.try { |f| error(f) },
        state.cancel_requested, state.cancel_trigger, state.compensating && !state.closed?, state.compensation_incomplete, steps,
        state.compensations.map { |id, s| loose_step(id, s, "compensation") },
        (WorkflowPresenter::BUILT_IN_QUERIES + (definition.try(&.queries.keys) || [] of String)).uniq, attributes(state), state.run, root(state),
        state.continued_from, state.continued_to, origin(state), state.updates.values.map { |u| update_view(u) }, state.versions)
    end

    private def step_view(step : Step, state : State) : Views::Step
      current = state.step(step.id)
      compensated = state.compensations["#{State::COMPENSATION_PREFIX}#{step.id}"]?.try(&.status.completed?) || false
      Views::Step.new(step.id, wire(step.kind), wire(current.status), step.depends_on, current.attempt,
        step.activity || current.activity, step.signal || current.signal, current.child_id, JobPayload.redact(current.input),
        JobPayload.redact(current.output), current.error.try { |e| error(e) }, current.started_at, current.closed_at, compensated,
        step.retry.max_attempts)
    end

    # A step the definition no longer describes (or a compensation): shown from what the history recorded.
    private def loose_step(id : String, current : StepState, kind : String = "activity") : Views::Step
      Views::Step.new(id, current.kind || kind, wire(current.status), [] of String, current.attempt, current.activity,
        current.signal, current.child_id, JobPayload.redact(current.input), JobPayload.redact(current.output), current.error.try { |e| error(e) },
        current.started_at, current.closed_at, false, 1)
    end

    def error(raw : JSON::Any) : Views::StepError
      hash = raw.as_h?
      return Views::StepError.new("error", JobPayload.redact_text(raw.to_s), false) unless hash

      Views::StepError.new(hash["type"]?.try(&.as_s?) || "error", JobPayload.redact_text(hash["message"]?.try(&.as_s?) || raw.to_s),
        hash["retryable"]?.try(&.as_bool?) || false)
    end

    def wire(value : Enum) : String
      value.to_s.underscore
    end
  end
end
