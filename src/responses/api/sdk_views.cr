module JoobQUI::Api::Views
  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkJobEnqueued, jid : String, queue : String, status : String do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkWorkflowStarted, id : String, created : Bool, status : String do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SdkWorkflowSignaled, id : String, accepted : Bool do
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
    timed_out : Array(String) do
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
end
