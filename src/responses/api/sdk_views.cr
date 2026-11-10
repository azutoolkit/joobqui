module JoobQUI::Api::Views
  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkJobEnqueued, jid : String, queue : String, status : String do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkWorkflowStarted, id : String, created : Bool, status : String do
    include JSON::Serializable
  end

  # A workflow run as the SDK client sees it (`GET /sdk/workflows/:id`, `/result`): payloads masked by key like the console's.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkWorkflowRun, id : String, name : String, status : String, closed : Bool, run : Int32, started_at : Int64,
    closed_at : Int64?, continued_to : String?, output : JSON::Any, failure : StepError?,
    attributes : Hash(String, JSON::Any), queries : Array(String) do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkWorkflowSignaled, id : String, accepted : Bool do
    include JSON::Serializable
  end

  # The verdict of a rate-limit reservation (`POST /sdk/rate-limit`): whether a slot was granted and, if not, how long
  # until one frees up.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkRateLimit, allowed : Bool, retry_after_ms : Int64 do
    include JSON::Serializable
  end

  # A Pro batch just created (`POST /sdk/batches`): its id, how many members it has and each member's enqueue answer.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkBatchCreated, batch_id : String, total : Int32, jobs : Array(SdkJobEnqueued) do
    include JSON::Serializable
  end

  # A Pro batch's progress (`GET /sdk/batches/:id`). `status` is `pending` until every member has completed or been
  # dead-lettered, then `success` (none dead) or `complete`.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkBatchStatus, batch_id : String, description : String?, status : String, total : Int32, pending : Int32,
    succeeded : Int32, failed : Int32, created_at : Int64, finished_at : Int64? do
    include JSON::Serializable
  end

  # The result of registering a code-declared schedule: its id, kind ("job"/"workflow") and whether it was new.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkScheduleRegistered, id : String, name : String, kind : String, created : Bool do
    include JSON::Serializable
  end

  # `created` is false when the gateway knew this version already (a no-op).
  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkBlueprintRegistered, name : String, blueprint_hash : String, created : Bool, definition : String? do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkWorkerRegistered, worker_id : String, status : String, ttl_ms : Int64 do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkLeasedTask,
    lease_token : String,
    kind : String,
    id : String,
    queue : String,
    name : String,
    attempt : Int32,
    max_retries : Int32,
    payload : JSON::Any,
    context : Hash(String, JSON::Any),
    workflow_id : String?,
    step_id : String?,
    checkpoints : Hash(String, JSON::Any),
    lease_until_ms : Int64,
    # An engine step's heartbeat timeout (`heartbeat_ms` in the blueprint): the handler must call `ctx.heartbeat()`
    # more often than this, which the SDK turns into `POST /sdk/tasks/:token/heartbeat`. Nil for every other task.
    heartbeat_ms : Int64? = nil do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkPollResponse, tasks : Array(SdkLeasedTask) do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkHeartbeatResponse, cancel_requested : Bool, lease_until_ms : Int64 do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkTaskOutcome, lease_token : String, status : String do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkJobsEnqueued, jobs : Array(SdkJobEnqueued) do
    include JSON::Serializable
  end

  # Why one item of a batched call failed: the code and message its single-task route would have answered with.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkItemError, status : Int32, code : String, message : String do
    include JSON::Serializable

    def self.from(error : Azu::Response::Error) : SdkItemError
      new(error.http_status, error.code, error.message.to_s)
    end
  end

  # `status` is `completed`, `stale`, `retrying`, `failed` or `dead`, as the single-task route answers, or `error`.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkAckResult, lease_token : String, status : String, error : SdkItemError? do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkAckResponse, results : Array(SdkAckResult) do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkLeaseRenewal, lease_token : String, cancel_requested : Bool, lease_until_ms : Int64, error : SdkItemError? do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkHeartbeatsResponse, leases : Array(SdkLeaseRenewal) do
    include JSON::Serializable
  end
end
