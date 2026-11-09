require "../../utils/client_presence"

module JoobQUI::Api::Endpoints::Sdk
  struct OpenApiEndpoint
    include Azu::Endpoint(NoInput, Endpoints::ApiDescription::Document)
    include Served

    get "/sdk/openapi.json"
    public!
    summary "Describe the Polyglot SDK Gateway API as an OpenAPI 3.1 document"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Endpoints::ApiDescription::Document
      Endpoints::ApiDescription::Document.new(@gateway.openapi_document.to_json)
    end
  end

  struct EnqueueJobEndpoint
    include Azu::Endpoint(EnqueueJobRequest, Azu::Response::Json(Views::SdkJobEnqueued))
    include Served

    post "/sdk/jobs"
    success_status 201
    summary "Enqueue a background job onto a queue"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkJobEnqueued)
      status 201
      Azu::Response::Json.new(@gateway.enqueue_job(enqueue_job_request, api))
    end
  end

  struct StartWorkflowEndpoint
    include Azu::Endpoint(StartWorkflowRequest, Azu::Response::Json(Views::SdkWorkflowStarted))
    include Served

    post "/sdk/workflows"
    success_status 201
    summary "Start a durable workflow execution"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkWorkflowStarted)
      status 201
      Azu::Response::Json.new(@gateway.start_workflow(start_workflow_request, api))
    end
  end

  struct RegisterScheduleEndpoint
    include Azu::Endpoint(RegisterScheduleRequest, Azu::Response::Json(Views::SdkScheduleRegistered))
    include Served

    post "/sdk/schedules"
    require_role :operator
    summary "Register a code-declared cron/recurring job or workflow schedule, idempotent by name"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkScheduleRegistered)
      Azu::Response::Json.new(@gateway.register_schedule(register_schedule_request, api))
    end
  end

  struct RateLimitEndpoint
    include Azu::Endpoint(RateLimitRequest, Azu::Response::Json(Views::SdkRateLimit))
    include Served

    post "/sdk/rate-limit"
    require_role :operator
    summary "Reserve one slot of a sliding-window rate limit (Pro)"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkRateLimit)
      Azu::Response::Json.new(@gateway.rate_limit(rate_limit_request, api))
    end
  end

  struct CreateBatchEndpoint
    include Azu::Endpoint(CreateBatchRequest, Azu::Response::Json(Views::SdkBatchCreated))
    include Served

    post "/sdk/batches"
    require_role :operator
    success_status 201
    summary "Create a Pro batch of jobs with completion callbacks, filled and sealed in one call (Pro)"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkBatchCreated)
      status 201
      Azu::Response::Json.new(@gateway.create_batch(create_batch_request, api))
    end
  end

  struct BatchStatusEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Json(Views::SdkBatchStatus))
    include Served

    get "/sdk/batches/:id"
    summary "Read a Pro batch's progress: pending, succeeded and failed members (Pro)"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkBatchStatus)
      Azu::Response::Json.new(@gateway.batch_status(params["id"]))
    end
  end

  struct SignalWorkflowEndpoint
    include Azu::Endpoint(SignalWorkflowRequest, Azu::Response::Json(Views::SdkWorkflowSignaled))
    include Served

    post "/sdk/workflows/:id/signal"
    summary "Deliver an asynchronous signal to a running workflow"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkWorkflowSignaled)
      Azu::Response::Json.new(@gateway.signal_workflow(params["id"], signal_workflow_request, api))
    end
  end

  # `POST /sdk/workflows/:id/updates`: 200 with the outcome (completed, rejected or failed), 202 when the handler did not
  # answer within wait_ms (status accepted). A reused update_id answers the first outcome.
  struct UpdateWorkflowEndpoint
    include Azu::Endpoint(UpdateWorkflowRequest, Json(Views::UpdateOutcome))
    include Served

    post "/sdk/workflows/:id/updates"
    summary "Send an update to a running workflow and wait for its outcome"
    description "Answers 200 with the outcome (completed, rejected or failed) or 202 with status accepted when the handler did not answer within wait_ms. A reused update_id answers the first outcome."

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Json(Views::UpdateOutcome)
      outcome, code = @gateway.update_workflow(params["id"], update_workflow_request, api)
      Json(Views::UpdateOutcome).new(outcome, code)
    end
  end

  struct DescribeWorkflowEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Json(Views::SdkWorkflowRun))
    include Served

    get "/sdk/workflows/:id"
    summary "Describe one workflow run: status, output, failure and search attributes"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkWorkflowRun)
      Azu::Response::Json.new(@gateway.describe_workflow(params["id"]))
    end
  end

  struct WorkflowResultEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Json(Views::SdkWorkflowRun))
    include Served

    get "/sdk/workflows/:id/result"
    summary "The outcome of a workflow, following continue-as-new; waits up to wait_ms for it to close"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkWorkflowRun)
      Azu::Response::Json.new(@gateway.workflow_result(params["id"], api.query["wait_ms"]?))
    end
  end

  struct WorkflowHistoryEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Json(Views::Items(JoobQPro::Workflows::HistoryEvent)))
    include Served

    get "/sdk/workflows/:id/history"
    summary "The events of a workflow run, after after_seq, at most limit"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::Items(JoobQPro::Workflows::HistoryEvent))
      Azu::Response::Json.new(@gateway.workflow_history(params["id"], api))
    end
  end

  struct QueryWorkflowEndpoint
    include Azu::Endpoint(QueryWorkflowRequest, Azu::Response::Json(Views::QueryResult))
    include Served

    post "/sdk/workflows/:id/query"
    summary "Ask a workflow run a read-only question"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::QueryResult)
      Azu::Response::Json.new(@gateway.query_workflow(params["id"], query_workflow_request.name))
    end
  end

  struct UpsertWorkflowAttributesEndpoint
    include Azu::Endpoint(UpsertWorkflowAttributesRequest, Azu::Response::Json(Views::AttributesChanged))
    include Served

    post "/sdk/workflows/:id/search-attributes"
    summary "Set and remove search attributes of a workflow's open run"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::AttributesChanged)
      body = upsert_workflow_attributes_request
      Azu::Response::Json.new(@gateway.upsert_workflow_attributes(params["id"], body.set, body.remove, api))
    end
  end

  struct RegisterBlueprintEndpoint
    include Azu::Endpoint(RegisterBlueprintRequest, Azu::Response::Json(Views::SdkBlueprintRegistered))
    include Served

    post "/sdk/blueprints"
    summary "Register a workflow blueprint, versioned by its content hash"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkBlueprintRegistered)
      Azu::Response::Json.new(@gateway.register_blueprint(register_blueprint_request, api))
    end
  end

  struct RegisterWorkerEndpoint
    include Azu::Endpoint(RegisterWorkerRequest, Azu::Response::Json(Views::SdkWorkerRegistered))
    include Served

    post "/sdk/workers/register"
    summary "Register or heartbeat a polyglot SDK worker"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkWorkerRegistered)
      Azu::Response::Json.new(@gateway.register_worker(register_worker_request))
    end
  end

  struct DeregisterWorkerEndpoint
    include Azu::Endpoint(NoInput, Azu::Response::Json(Views::SdkWorkerRegistered))
    include Served

    post "/sdk/workers/:id/deregister"
    summary "Deregister a polyglot SDK worker on shutdown"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkWorkerRegistered)
      Azu::Response::Json.new(@gateway.deregister_worker(params["id"]))
    end
  end

  struct PollTasksEndpoint
    include Azu::Endpoint(PollTasksRequest, Azu::Response::Json(Views::SdkPollResponse))
    include Served

    post "/sdk/tasks/poll"
    summary "Claim due jobs and workflow steps from unpaused queues"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkPollResponse)
      Azu::Response::Json.new(@gateway.poll_tasks(poll_tasks_request, -> { !ClientPresence.gone?(context) }))
    end
  end

  struct HeartbeatTaskEndpoint
    include Azu::Endpoint(HeartbeatTaskRequest, Azu::Response::Json(Views::SdkHeartbeatResponse))
    include Served

    post "/sdk/tasks/:token/heartbeat"
    summary "Extend an active task lease and check for cancellation"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkHeartbeatResponse)
      Azu::Response::Json.new(@gateway.heartbeat_task(params["token"], heartbeat_task_request))
    end
  end

  struct CompleteTaskEndpoint
    include Azu::Endpoint(CompleteTaskRequest, Azu::Response::Json(Views::SdkTaskOutcome))
    include Served

    post "/sdk/tasks/:token/complete"
    summary "Commit task completion and output"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkTaskOutcome)
      Azu::Response::Json.new(@gateway.complete_task(params["token"], complete_task_request))
    end
  end

  struct FailTaskEndpoint
    include Azu::Endpoint(FailTaskRequest, Azu::Response::Json(Views::SdkTaskOutcome))
    include Served

    post "/sdk/tasks/:token/fail"
    summary "Record structured polyglot task failure and stack frames"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkTaskOutcome)
      Azu::Response::Json.new(@gateway.fail_task(params["token"], fail_task_request))
    end
  end

  struct EnqueueJobsEndpoint
    include Azu::Endpoint(EnqueueJobsRequest, Azu::Response::Json(Views::SdkJobsEnqueued))
    include Served

    post "/sdk/jobs/batch"
    success_status 201
    summary "Enqueue up to 500 background jobs in one call"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkJobsEnqueued)
      status 201
      Azu::Response::Json.new(@gateway.enqueue_jobs(enqueue_jobs_request, api))
    end
  end

  struct HeartbeatTasksEndpoint
    include Azu::Endpoint(HeartbeatTasksRequest, Azu::Response::Json(Views::SdkHeartbeatsResponse))
    include Served

    post "/sdk/tasks/heartbeat"
    summary "Extend every lease a worker holds in one call and check each for cancellation"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkHeartbeatsResponse)
      Azu::Response::Json.new(@gateway.heartbeat_tasks(heartbeat_tasks_request))
    end
  end

  struct AckTasksEndpoint
    include Azu::Endpoint(AckTasksRequest, Azu::Response::Json(Views::SdkAckResponse))
    include Served

    post "/sdk/tasks/ack"
    summary "Settle up to 100 task leases in one call, each completed or failed"

    def initialize(@gateway : Resources::SdkGateway)
    end

    def call : Azu::Response::Json(Views::SdkAckResponse)
      Azu::Response::Json.new(@gateway.ack_tasks(ack_tasks_request))
    end
  end
end
