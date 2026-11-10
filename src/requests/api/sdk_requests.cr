module JoobQUI::Api::Endpoints::Sdk
  struct EnqueueJobRequest
    include Contract

    getter queue : String
    getter job_type : String
    @[URI::Params::Field(ignore: true)]
    getter payload : JSON::Any = JSON::Any.new({} of String => JSON::Any)
    @[URI::Params::Field(ignore: true)]
    getter context : Hash(String, JSON::Any) = {} of String => JSON::Any
    getter jid : String? = nil
    getter max_retries : Int32 = 3
    getter delay_ms : Int64 = 0_i64
    # Absolute time to run the job, in unix epoch milliseconds. When set it wins over `delay_ms`; a value at or before
    # "now" runs immediately, and it is clamped to at most a year out. Nil leaves `delay_ms` in charge.
    getter run_at_ms : Int64? = nil
    getter encrypt_fields : Array(String) = [] of String
    getter unique_key : String? = nil
    getter unique_ttl_ms : Int64? = nil
    # When a `unique_key` is held: "while_locked" (default; the lock lives for its TTL — Core), "until_executing"
    # (released the moment the job is claimed), or "until_executed" (released when the job completes successfully). The
    # two release modes are a Pro feature. The gateway validates the value and gates it.
    getter unique_mode : String = "while_locked"
    # Lifetime of the job, in ms from when it is due (after `delay_ms` or at `run_at_ms`); a job still waiting then is
    # dead-lettered as JobExpired instead of handed out. Nil uses JoobQ's configured `expires`.
    getter expires_ms : Int64? = nil
    # The per-run deadline from the moment a worker claims the job; the gateway fails the run as JobTimeout when it
    # passes (a retry is spent). Nil means none.
    getter timeout_ms : Int64? = nil

    def initialize(@queue, @job_type, @payload = JSON::Any.new({} of String => JSON::Any),
                   @context = {} of String => JSON::Any, @jid = nil, @max_retries = 3, @delay_ms = 0_i64,
                   @encrypt_fields = [] of String, @unique_key = nil, @unique_ttl_ms = nil,
                   @expires_ms = nil, @timeout_ms = nil, @run_at_ms = nil, @unique_mode = "while_locked")
    end

    UNIQUE_MODES = {"while_locked", "until_executing", "until_executed"}

    validate queue, presence: true, size: 1..128, message: "queue is required (1..128 chars)"
    validate job_type, presence: true, size: 1..200, message: "job_type is required (1..200 chars)"
    validate max_retries, gte: 0, lte: 100, message: "max_retries must be between 0 and 100"
    validate delay_ms, gte: 0, lte: 86_400_000_i64, message: "delay_ms must be between 0 and 86400000"

    # expires_ms, timeout_ms and run_at_ms are nilable, so they are range-checked in SdkJobWriter rather than by the
    # schema macro.

    # Delay in ms from `now` (unix ms) before the job becomes ready: an absolute `run_at_ms` wins over the relative
    # `delay_ms`; a run_at at or before now yields 0, and it is clamped to at most a year out so a bad clock cannot
    # park a job indefinitely.
    def effective_delay_ms(now : Int64) : Int64
      if at = run_at_ms
        (at - now).clamp(0_i64, 31_536_000_000_i64)
      else
        delay_ms
      end
    end
  end

  # `POST /sdk/rate-limit`: reserve one slot of a sliding-window rate limit (Pro). `key` is the caller-owned bucket
  # (e.g. a tenant or job class); `limit` requests per `period_ms`. Answers whether the slot was granted.
  struct RateLimitRequest
    include Contract

    getter key : String
    getter limit : Int32
    getter period_ms : Int64

    def initialize(@key, @limit, @period_ms)
    end

    validate key, presence: true, size: 1..200, message: "key is required (1..200 chars)"
    validate limit, gte: 1, lte: 10_000_000, message: "limit must be between 1 and 10000000"
    validate period_ms, gte: 1_i64, lte: 86_400_000_i64, message: "period_ms must be between 1 and 86400000 (24h)"
  end

  # `POST /sdk/batches`: a Pro batch, created, filled and sealed in one call. `jobs` are its members (1 to 1000, each what
  # `POST /sdk/jobs` takes, without a `unique_key`); each `on_*` is a callback job, enqueued once when the batch reaches
  # that point, with `{"batch": {id, kind, total, succeeded, failed}}` merged into its payload.
  struct CreateBatchRequest
    include Contract

    getter description : String? = nil
    @[URI::Params::Field(ignore: true)]
    getter jobs : Array(EnqueueJobRequest) = [] of EnqueueJobRequest
    @[URI::Params::Field(ignore: true)]
    getter on_complete : EnqueueJobRequest? = nil
    @[URI::Params::Field(ignore: true)]
    getter on_success : EnqueueJobRequest? = nil
    @[URI::Params::Field(ignore: true)]
    getter on_failure : EnqueueJobRequest? = nil

    def initialize(@jobs = [] of EnqueueJobRequest, @description = nil, @on_complete = nil, @on_success = nil,
                   @on_failure = nil)
    end

    # The callbacks by kind, in the order they fire when several are due at once.
    def callbacks : Array(Tuple(String, EnqueueJobRequest))
      list = [] of Tuple(String, EnqueueJobRequest)
      on_failure.try { |cb| list << {"on_failure", cb} }
      on_success.try { |cb| list << {"on_success", cb} }
      on_complete.try { |cb| list << {"on_complete", cb} }
      list
    end
  end

  # `POST /sdk/schedules`: a code-declared cron/recurring job or workflow schedule, registered idempotently by name.
  struct RegisterScheduleRequest
    include Contract

    getter name : String
    getter kind : String = "job" # "job" or "workflow"
    getter cron : String? = nil
    getter every : String? = nil
    getter timezone : String = "UTC"
    # job schedules
    getter queue : String? = nil
    getter job_type : String? = nil
    @[URI::Params::Field(ignore: true)]
    getter payload : JSON::Any = JSON::Any.new({} of String => JSON::Any)
    getter max_retries : Int32 = 3
    getter encrypt_fields : Array(String) = [] of String
    getter unique_key : String? = nil
    # workflow schedules
    getter workflow : String? = nil
    @[URI::Params::Field(ignore: true)]
    getter input : JSON::Any = JSON::Any.new(nil)

    def initialize(@name, @kind = "job", @cron = nil, @every = nil, @timezone = "UTC", @queue = nil, @job_type = nil,
                   @payload = JSON::Any.new({} of String => JSON::Any), @max_retries = 3, @encrypt_fields = [] of String,
                   @unique_key = nil, @workflow = nil, @input = JSON::Any.new(nil))
    end

    validate name, presence: true, size: 1..200, message: "name is required (1..200 chars)"
    validate kind, presence: true, size: 1..32, message: "kind is required"
    validate max_retries, gte: 0, lte: 100, message: "max_retries must be between 0 and 100"
  end

  struct StartWorkflowRequest
    include Contract

    getter name : String
    @[URI::Params::Field(ignore: true)]
    getter input : JSON::Any = JSON::Any.new(nil)
    @[URI::Params::Field(ignore: true)]
    getter context : Hash(String, JSON::Any) = {} of String => JSON::Any
    getter id : String? = nil
    @[URI::Params::Field(ignore: true)]
    getter search_attributes : Hash(String, JSON::Any)? = nil
    getter build : String? = nil

    def initialize(@name, @input = JSON::Any.new(nil), @context = {} of String => JSON::Any,
                   @id = nil, @search_attributes = nil, @build = nil)
    end

    validate name, presence: true, size: 1..200, message: "name is required (1..200 chars)"
  end

  struct SignalWorkflowRequest
    include Contract

    getter name : String
    @[URI::Params::Field(ignore: true)]
    getter payload : JSON::Any = JSON::Any.new(nil)

    def initialize(@name, @payload = JSON::Any.new(nil))
    end

    validate name, presence: true, size: 1..200, message: "name is required"
  end

  # `POST /sdk/workflows/:id/updates`: the update's name, its input, an optional id (a retry with the same id answers
  # the first outcome) and how long to wait for the handler (milliseconds, 100 to 30000).
  struct UpdateWorkflowRequest
    include Contract

    getter name : String
    getter update_id : String?
    getter wait_ms : Int64?
    @[URI::Params::Field(ignore: true)]
    getter input : JSON::Any = JSON::Any.new(nil)

    def initialize(@name, @update_id = nil, @wait_ms = nil, @input = JSON::Any.new(nil))
    end

    validate name, presence: true, size: 1..200, message: "name is required"
  end

  # `POST /sdk/workflows/:id/query`: ask a run one of its declared (or built-in) read-only questions.
  struct QueryWorkflowRequest
    include Contract

    getter name : String

    def initialize(@name)
    end

    validate name, presence: true, size: 1..200, message: "name is required"
  end

  # `POST /sdk/workflows/:id/search-attributes`: set and/or remove search attributes of the open run.
  struct UpsertWorkflowAttributesRequest
    include Contract

    @[URI::Params::Field(ignore: true)]
    getter set : JSON::Any?
    @[URI::Params::Field(ignore: true)]
    getter remove : JSON::Any?

    def initialize(@set : JSON::Any? = nil, @remove : JSON::Any? = nil)
    end
  end

  # A worker's workflow blueprint (`templates/sdks/CONTRACT.md`, "Blueprint registration").
  struct RegisterBlueprintRequest
    include Contract

    getter name : String
    getter sdk_language : String
    getter worker_id : String? = nil
    @[URI::Params::Field(ignore: true)]
    getter blueprint : JSON::Any = JSON::Any.new(nil)

    def initialize(@name, @sdk_language, @blueprint = JSON::Any.new(nil), @worker_id = nil)
    end

    validate name, presence: true, size: 1..200, message: "name is required (1..200 chars)"
    validate sdk_language, presence: true, size: 1..32, message: "sdk_language is required"
  end

  struct RegisterWorkerRequest
    include Contract

    getter worker_id : String
    getter sdk_language : String
    getter sdk_version : String = "0.1.0"
    getter service_name : String? = nil
    getter team : String? = nil
    getter host : String = "worker"
    getter pid : Int64 = 1_i64
    getter task_queues : Array(String)
    getter concurrency : Int32 = 4
    getter active_leases : Int32 = 0
    getter poll_latency_ms : Float64? = nil
    getter delivery_mode : String = "poll"
    getter callback_url : String? = nil
    getter rss_kb : Int64 = 0_i64
    getter cpu_pct : Float64 = 0.0

    def initialize(@worker_id, @sdk_language, @task_queues, @sdk_version = "0.1.0",
                   @service_name = nil, @host = "worker", @pid = 1_i64, @concurrency = 4,
                   @active_leases = 0, @poll_latency_ms = nil, @delivery_mode = "poll",
                   @callback_url = nil, @rss_kb = 0_i64, @cpu_pct = 0.0, @team = nil)
    end

    validate worker_id, presence: true, size: 1..200, message: "worker_id is required"
    validate sdk_language, presence: true, size: 1..32, message: "sdk_language is required"
    validate concurrency, gte: 1, lte: 1000, message: "concurrency must be between 1 and 1000"
  end

  struct PollTasksRequest
    include Contract

    getter worker_id : String
    getter task_queues : Array(String)
    getter max_tasks : Int32 = 1
    getter timeout_ms : Int64 = 0_i64
    getter lease_ttl_ms : Int64 = 30_000_i64

    def initialize(@worker_id, @task_queues, @max_tasks = 1, @timeout_ms = 0_i64, @lease_ttl_ms = 30_000_i64)
    end

    validate worker_id, presence: true, size: 1..200, message: "worker_id is required"
    validate max_tasks, gte: 1, lte: 100, message: "max_tasks must be between 1 and 100"
    validate timeout_ms, gte: 0, lte: 25_000_i64, message: "timeout_ms must be between 0 and 25000"
    validate lease_ttl_ms, gte: 1_000_i64, lte: 300_000_i64, message: "lease_ttl_ms must be between 1000 and 300000"
  end

  struct HeartbeatTaskRequest
    include Contract

    getter worker_id : String
    getter lease_ttl_ms : Int64 = 30_000_i64

    def initialize(@worker_id, @lease_ttl_ms = 30_000_i64)
    end

    validate worker_id, presence: true, size: 1..200, message: "worker_id is required"
    validate lease_ttl_ms, gte: 1_000_i64, lte: 300_000_i64, message: "lease_ttl_ms must be between 1000 and 300000"
  end

  struct CompleteTaskRequest
    include Contract

    getter worker_id : String
    @[URI::Params::Field(ignore: true)]
    getter output : JSON::Any = JSON::Any.new(nil)

    def initialize(@worker_id, @output = JSON::Any.new(nil))
    end

    validate worker_id, presence: true, size: 1..200, message: "worker_id is required"
  end

  struct FailTaskRequest
    include Contract

    getter worker_id : String
    getter error_class : String
    getter error_message : String
    getter retryable : Bool = true
    getter sdk_language : String = "unknown"
    @[URI::Params::Field(ignore: true)]
    getter stack_frames : Array(Views::PolyglotFrame) = [] of Views::PolyglotFrame
    getter raw_stacktrace : String? = nil

    def initialize(@worker_id, @error_class, @error_message, @retryable = true,
                   @sdk_language = "unknown", @stack_frames = [] of Views::PolyglotFrame,
                   @raw_stacktrace = nil)
    end

    validate worker_id, presence: true, size: 1..200, message: "worker_id is required"
    validate error_class, presence: true, size: 1..200, message: "error_class is required"
    validate error_message, presence: true, size: 1..4000, message: "error_message is required"
  end

  # `POST /sdk/jobs/batch`: up to `SdkGateway::MAX_ENQUEUE_BATCH` jobs, each what `POST /sdk/jobs` takes.
  struct EnqueueJobsRequest
    include Contract

    @[URI::Params::Field(ignore: true)]
    getter jobs : Array(EnqueueJobRequest) = [] of EnqueueJobRequest

    def initialize(@jobs = [] of EnqueueJobRequest)
    end
  end

  # One lease in `POST /sdk/tasks/heartbeat`: its token.
  struct LeaseHeartbeat
    include JSON::Serializable

    getter token : String

    def initialize(@token)
    end
  end

  # `POST /sdk/tasks/heartbeat`: renews every lease a worker holds in one call.
  struct HeartbeatTasksRequest
    include Contract

    getter worker_id : String
    getter lease_ttl_ms : Int64 = 30_000_i64
    @[URI::Params::Field(ignore: true)]
    getter leases : Array(LeaseHeartbeat) = [] of LeaseHeartbeat

    def initialize(@worker_id, @leases = [] of LeaseHeartbeat, @lease_ttl_ms = 30_000_i64)
    end

    validate worker_id, presence: true, size: 1..200, message: "worker_id is required"
    validate lease_ttl_ms, gte: 1_000_i64, lte: 300_000_i64, message: "lease_ttl_ms must be between 1000 and 300000"
  end

  # One outcome in `POST /sdk/tasks/ack`: `complete` carries what `POST /sdk/tasks/:token/complete` takes, `fail` what
  # `POST /sdk/tasks/:token/fail` takes.
  struct AckItem
    include JSON::Serializable

    getter token : String
    getter outcome : String
    getter output : JSON::Any = JSON::Any.new(nil)
    getter error_class : String? = nil
    getter error_message : String? = nil
    getter retryable : Bool = true
    getter sdk_language : String = "unknown"
    getter stack_frames : Array(Views::PolyglotFrame) = [] of Views::PolyglotFrame
    getter raw_stacktrace : String? = nil

    def initialize(@token, @outcome, @output = JSON::Any.new(nil), @error_class = nil,
                   @error_message = nil, @retryable = true, @sdk_language = "unknown",
                   @stack_frames = [] of Views::PolyglotFrame, @raw_stacktrace = nil)
    end

    def complete_request(worker_id : String) : CompleteTaskRequest
      CompleteTaskRequest.new(worker_id, output).tap(&.errors)
    end

    # Checked as the fail route checks its body: an item without an error class or message is refused.
    def fail_request(worker_id : String) : FailTaskRequest
      FailTaskRequest.new(worker_id, error_class.to_s, error_message.to_s, retryable, sdk_language, stack_frames,
        raw_stacktrace).tap(&.errors)
    end
  end

  # `POST /sdk/tasks/ack`: settles up to `SdkGateway::MAX_ACK_BATCH` leases of one worker.
  struct AckTasksRequest
    include Contract

    getter worker_id : String
    @[URI::Params::Field(ignore: true)]
    getter items : Array(AckItem) = [] of AckItem

    def initialize(@worker_id, @items = [] of AckItem)
    end

    validate worker_id, presence: true, size: 1..200, message: "worker_id is required"
  end
end
