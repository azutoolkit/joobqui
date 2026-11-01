module JoobQUI::Api::Resources
  # Cancellation scopes: cancelling one group of steps of a running workflow while the rest goes on. What a scope is, and what
  # became of each one, is part of the run's detail (`WorkflowPresenter#scopes`).
  #
  # Operator, like cancelling the whole workflow: the scope's completed steps that have a compensation are undone. A scope
  # that is `non_cancellable` (shielded cleanup) is refused. The reason is free text: it is masked and cut before it is stored
  # in the history, and the audit row holds the scope id and the same shortened text, never more.
  class WorkflowScopes
    include JoobQPro::Workflows

    MAX_REASON = 500
    DEFAULT    = "scope cancelled"

    def initialize(@client : Client, @presenter : WorkflowPresenter)
    end

    def routes(router : Router) : Nil
      router.post("/workflows/:id/scopes/:scope/cancel", summary: "Cancel one cancellation scope of a running workflow", status: 204, errors: [404, 409, 422],
        description: "Steps of the scope that have not started are cancelled, activities already running are waited for, then its completed steps are compensated. 409 when there is nothing to cancel (the run or the scope has finished, or is already being cancelled); 422 scope_not_cancellable for a shielded scope.",
        body: OpenApi.object({"reason" => {type: "string", maxLength: MAX_REASON}})) { |req| Endpoint.serve(Endpoints::WorkflowScopes::CancelEndpoint.new(self), req) }
    end

    def cancel(req : Request) : Nil
      id, scope = req.params["id"], req.params["scope"]
      reason = req.optional_string("reason").try { |text| Api.clean(JobPayload.redact_text(text), MAX_REASON) }.presence || DEFAULT
      req.audit("workflow.scope_cancel", Api.clean("#{id} #{scope}", 300), "reason: #{Api.clean(reason, 200)}")
      state = EngineErrors.translate { @client.describe(id) }
      declared = @presenter.definition(state).try(&.scopes) || raise NotFound.new("Workflow #{Api.clean(state.name, 100).inspect} is not registered")
      found = declared.find { |candidate| candidate.id == scope } || raise NotFound.new("The workflow has no scope #{Api.clean(scope, 100).inspect}")
      raise Error.new(422, "scope_not_cancellable", "Scope #{Api.clean(scope, 100).inspect} is non-cancellable: it is cleanup that must run") if found.non_cancellable

      cancelled = EngineErrors.translate { @client.cancel_scope(id, scope, reason) }
      raise Conflict.new("Nothing to cancel: the workflow has finished or is being cancelled, or the scope has finished or is already being cancelled") unless cancelled
    end
  end
end
