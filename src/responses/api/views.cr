# Wire shapes. They mirror `frontend/types/*.ts`; null fields are emitted (not omitted), as the contract says.
module JoobQUI::Api::Views
  # `source`: `config` (the JoobQ configuration; change it there) or `console` (set with PUT /queues/:name/throttle).
  record Throttle, limit : Int32, period_ms : Int64, source : String = "config" do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record Queue, name : String, size : Int64, processing : Int64, dead : Int64, workers_total : Int32,
    workers_running : Int32, concurrency : Int32, paused : Bool, throttle : Throttle?, throughput : Float64 do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record DeadLetter, jid : String, queue : String, failed_at : Int64, error : String?, job : JSON::Any,
    redrivable : Bool do
    include JSON::Serializable

    def self.from(entry : JoobQ::DeadLetterQueue::Entry) : DeadLetter
      new(entry.jid, entry.queue, entry.failed_at, JobPayload.redact_text(entry.error), JobPayload.redact(entry.job), entry.redrivable?)
    end
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record Page(T), items : Array(T), next_cursor : String? do
    include JSON::Serializable
  end

  # `POST /workflows/:id/query`: what the run's query handler answered, whatever JSON that is.
  record QueryResult, result : JSON::Any do
    include JSON::Serializable
  end

  record Items(T), items : Array(T) do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record Session, user : String, expires_at : Int64?, role : String, mfa_enrolling : Bool = false do
    include JSON::Serializable
  end

  # The account just created, by the name it signs in as. `verification_required` says the account stays inactive until
  # the link mailed to it is followed.
  record Account, user : String, verification_required : Bool = false do
    include JSON::Serializable
  end

  record Series, t : Int64, v : Float64 do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record Kpis, active_workflows : Int64, throughput_per_sec : Float64, failed_workflows : Int64,
    dlq_count : Int64, worker_nodes : Int32, p99_ms : Int64? do
    include JSON::Serializable
  end

  record Latency, p50 : Array(Series), p95 : Array(Series), p99 : Array(Series) do
    include JSON::Serializable
  end

  # `queue` is set when the latency series (and `kpis.p99_ms`) are of one queue; `queues` lists those that ran jobs.
  record Telemetry, window : String, kpis : Kpis, throughput : Array(Series), latency : Latency,
    queue : String? = nil, queues : Array(String) = [] of String do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record StepError, type : String, message : String, retryable : Bool,
    sdk_language : String? = nil, stack_frames : Array(PolyglotFrame)? = nil, raw_stacktrace : String? = nil do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record Step, id : String, kind : String, status : String, depends_on : Array(String), attempt : Int32,
    activity : String?, signal : String?, child_id : String?, input : JSON::Any, output : JSON::Any,
    error : StepError?, started_at : Int64?, closed_at : Int64?, compensated : Bool, max_attempts : Int32, scope : String? = nil do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record WorkflowSummary, id : String, name : String, status : String, started_at : Int64, closed_at : Int64?,
    def_hash : String, seq : Int64, parent_id : String?, steps_total : Int32, steps_done : Int32,
    attributes : Hash(String, JSON::Any) = {} of String => JSON::Any, run : Int32 = 1, root_id : String = "",
    continued_from : String? = nil, continued_to : String? = nil, schedule : WorkflowOrigin? = nil,
    build : WorkflowBuild? = nil do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record WorkflowDetail, id : String, name : String, status : String, started_at : Int64, closed_at : Int64?,
    def_hash : String, seq : Int64, parent_id : String?, steps_total : Int32, steps_done : Int32,
    input : JSON::Any, output : JSON::Any, failure : StepError?, cancel_requested : Bool, cancel_trigger : String, compensating : Bool,
    compensation_incomplete : Bool, steps : Array(Step), compensations : Array(Step), queries : Array(String),
    attributes : Hash(String, JSON::Any) = {} of String => JSON::Any, run : Int32 = 1, root_id : String = "",
    continued_from : String? = nil, continued_to : String? = nil, schedule : WorkflowOrigin? = nil,
    updates : Array(WorkflowUpdate) = [] of WorkflowUpdate, versions : Hash(String, Int32) = {} of String => Int32,
    build : WorkflowBuild? = nil, build_status : BuildStatus? = nil, scopes : Array(WorkflowScope) = [] of WorkflowScope do
    include JSON::Serializable
  end
end
