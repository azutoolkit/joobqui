module JoobQUI::Api::Resources
  # Turns an engine `State` (plus the definition it was started with) into the console's wire shapes.
  class WorkflowPresenter
    include JoobQPro::Workflows

    def initialize(@definitions : DefinitionCache)
    end

    def definition(state : State) : Definition?
      @definitions.for(state)
    end

    def summary(state : State) : Views::WorkflowSummary
      definition = @definitions.for(state)
      Views::WorkflowSummary.new(state.workflow_id, state.name, wire(state.status), state.started_at || 0_i64,
        state.closed_at, state.def_hash, state.seq, state.parent_id, definition.try(&.steps.size) || state.steps.size,
        state.steps.values.count(&.terminal?))
    end

    def detail(state : State) : Views::WorkflowDetail
      definition = @definitions.for(state)
      steps = definition ? definition.steps.map { |step| step_view(step, state) } : state.steps.map { |id, s| loose_step(id, s) }
      Views::WorkflowDetail.new(state.workflow_id, state.name, wire(state.status), state.started_at || 0_i64,
        state.closed_at, state.def_hash, state.seq, state.parent_id, steps.size, state.steps.values.count(&.terminal?),
        JobPayload.redact(state.input), JobPayload.redact(state.output || JSON::Any.new(nil)), state.failure.try { |f| error(f) },
        state.cancel_requested, state.cancel_trigger, state.compensating && !state.closed?, state.compensation_incomplete, steps,
        state.compensations.map { |id, s| loose_step(id, s, "compensation") },
        (Query::BUILT_IN + (definition.try(&.queries.keys) || [] of String)).uniq)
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

    private def error(raw : JSON::Any) : Views::StepError
      hash = raw.as_h?
      return Views::StepError.new("error", JobPayload.redact_text(raw.to_s), false) unless hash

      Views::StepError.new(hash["type"]?.try(&.as_s?) || "error", JobPayload.redact_text(hash["message"]?.try(&.as_s?) || raw.to_s),
        hash["retryable"]?.try(&.as_bool?) || false)
    end

    private def wire(value : Enum) : String
      value.to_s.underscore
    end
  end
end
