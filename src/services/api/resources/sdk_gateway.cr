module JoobQUI::Api::Resources
  # Embedded Polyglot SDK Gateway (`/api/v1/sdk/*`).
  # Exposes ONLY Producer + Worker Execution operations (zero management routes: pause, resume, redrive,
  # cancel, terminate, and concurrency resizing happen exclusively in `/ui/` and are enforced here).
  class SdkGateway
    LEASE_PREFIX = "joobqui:sdk:lease:"
    # A leased task's in-flight copy (`<prefix><queue>`). Outside JoobQ's `Keys.processing` lists on purpose: JoobQ
    # 0.6+ returns those to their queue when no live JoobQ owner holds them, which would run a leased task twice. An
    # expired lease is queued again by the gateway's sweeper alone, from the lease record.
    PROCESSING_PREFIX = "joobqui:sdk:processing:"
    ACTIVE_PREFIX     = "joobqui:sdk:active:"
    # Open leases by deadline (token => lease_until_ms): the sweeper queues a task again once its lease has passed.
    LEASES = "joobqui:sdk:leases"
    # How long a lease's record outlives its deadline, so the sweeper can still read it.
    LEASE_GRACE_MS = 600_000_i64
    LEASE_EXPIRED  = "LeaseExpired"
    JOB_TIMEOUT    = "JobTimeout"
    JOB_EXPIRED    = "JobExpired"
    SWEEP_EVERY    = 250.milliseconds
    MAX_WAIT_MS    = 31_536_000_000_i64 # a year
    # A waiting long poll is woken when a task arrives (`SdkNotify`); it also looks at Redis this often, so a lost
    # notification (a JoobQ producer that publishes none, a listener reconnecting) delays a task, never strands it.
    FALLBACK_CHECK = 1.second
    # The most items one batched call carries (`POST /sdk/tasks/ack`, `POST /sdk/tasks/heartbeat`, `POST /sdk/jobs/batch`).
    MAX_ACK_BATCH       = 100
    MAX_HEARTBEAT_BATCH = 500
    MAX_ENQUEUE_BATCH   = 500

    Log = ::Log.for("joobqui.sdk_gateway")

    SUPPORTED_LANGUAGES = %w[go ruby python java rust typescript php dotnet elixir crystal]

    THROTTLE_PREFIX = "joobqui:sdk:throttle:"

    # Claims one task atomically: moves the head of the queue into its processing list (so a crash between the claim
    # and recording the lease cannot lose the job, unlike a separate LPOP + LPUSH) and, in the same call, records the
    # lease, its deadline and the active-lease counter. Returns `{raw, lease_json}` (`lease_json` empty for a
    # malformed task, which stays in processing for inspection), or nil when the queue is empty. The lease fields are
    # derived here, once, and read back from the one stored lease. KEYS[1] is the queue's list (`JoobQ::Keys.queue`),
    # ARGV[6] the queue's name, which the lease records.
    CLAIM = <<-LUA
      local raw = redis.call('LMOVE', KEYS[1], KEYS[2], 'LEFT', 'LEFT')
      if not raw then return {} end
      local ok, doc = pcall(cjson.decode, raw)
      if not ok or type(doc) ~= 'table' then return {raw} end
      local token, worker_id = ARGV[1], ARGV[2]
      local now, until_ms, grace = tonumber(ARGV[3]), tonumber(ARGV[4]), tonumber(ARGV[5])
      local wf = doc.workflow_id
      if wf == cjson.null then wf = nil end
      local step = doc.step_id
      if step == cjson.null then step = nil end
      local kind = doc.kind
      if kind == nil or kind == cjson.null then
        if wf and step then kind = 'activity' else kind = 'job' end
      end
      local id = doc.jid or wf or token
      local name = doc.activity or doc.type or doc.job_type or ARGV[6]
      local max_retries = doc.max_retries
      if max_retries == nil or max_retries == cjson.null then max_retries = 3 end
      local retries_left = doc.retries
      if retries_left == nil or retries_left == cjson.null then retries_left = max_retries end
      local attempt = doc.attempt
      if attempt == nil or attempt == cjson.null then
        attempt = max_retries - retries_left + 1
        if attempt < 1 then attempt = 1 end
        if attempt > 1000 then attempt = 1000 end
      end
      local lease = { lease_token = token, worker_id = worker_id, kind = kind, id = id, queue = ARGV[6],
        name = name, attempt = attempt, max_retries = max_retries, raw_job = raw, started_at = now,
        lease_until_ms = until_ms }
      if wf then lease.workflow_id = wf end
      if step then lease.step_id = step end
      -- a job's timeout_ms bounds this run: renewals stop extending the lease at that moment
      local run_timeout = tonumber(doc.timeout_ms)
      if not wf and run_timeout and run_timeout > 0 then
        lease.run_deadline_ms = now + math.floor(run_timeout)
        if until_ms > lease.run_deadline_ms then
          until_ms = lease.run_deadline_ms -- the reaper ends the run at its deadline, not a lease later
          lease.lease_until_ms = until_ms
        end
      end
      local lease_json = cjson.encode(lease)
      redis.call('SET', KEYS[3], lease_json, 'PX', grace)
      redis.call('ZADD', KEYS[4], until_ms, token)
      redis.call('INCR', KEYS[5])
      redis.call('EXPIRE', KEYS[5], 300)
      return {raw, lease_json}
      LUA

    record StoredLease,
      lease_token : String,
      worker_id : String,
      kind : String,
      id : String,
      queue : String,
      name : String,
      attempt : Int32,
      max_retries : Int32,
      raw_job : String,
      workflow_id : String?,
      step_id : String?,
      started_at : Int64,
      lease_until_ms : Int64,
      run_deadline_ms : Int64? = nil do
      include JSON::Serializable
    end

    @sweeper_running = false
    @sweeper_done = ::Channel(Nil).new(1)

    getter blueprints : SdkBlueprints
    getter notifier : SdkNotify
    getter writer : SdkJobWriter
    getter batches : SdkBatches
    getter schedule_store : JoobQUI::Schedules::SdkStore

    # `client` and `workflow_schedules` are present only with a valid Pro licence; without one the gateway still serves
    # the Core job routes (enqueue, poll, ack of non-workflow jobs) and answers `402 pro_required` on the workflow and
    # workflow-schedule routes (see `client!`).
    def initialize(@store : JoobQ::RedisStore, @workflows : JoobQPro::Workflows::Store,
                   @client : JoobQPro::Workflows::Client?, @version : String = ::JoobQUI::VERSION, blueprints : SdkBlueprints? = nil,
                   notifier : SdkNotify? = nil, schedule_store : JoobQUI::Schedules::SdkStore? = nil,
                   @workflow_schedules : JoobQPro::Workflows::Schedules? = nil,
                   @workflow_reads : Workflows? = nil, @attribute_routes : SearchAttributeRoutes? = nil,
                   @workflow_lifecycle : WorkflowLifecycle? = nil)
      @redis = @store.redis
      @blueprints = blueprints || SdkBlueprints.new(@redis)
      @notifier = notifier || SdkNotify.new(@redis, -> { RedisConfig.current.client })
      @writer = SdkJobWriter.new(@redis, @notifier)
      @batches = SdkBatches.new(@redis, @writer, @notifier)
      @schedule_store = schedule_store || JoobQUI::Schedules::SdkStore.new(@redis)
      @queue_throttles = QueueThrottles.new(@redis)
    end

    # The workflow engine client for a Pro-backed path; raises `402 pro_required` when the deployment has no valid Pro
    # licence. Core job routes never call this.
    private def client! : JoobQPro::Workflows::Client
      @client || raise ProRequired.new
    end

    DESCRIPTION = "Producer and Worker Execution API for polyglot JoobQ & JoobQ Pro SDKs. Management operations (pause, resume, redrive, cancel, terminate) are intentionally excluded and performed exclusively in the JoobQUI operator console."

    # Builds a standalone Azu::App with only the SDK endpoints so `GET /api/v1/sdk/openapi.json`
    # and `./bin/joobqui-selfhosted sdk:openapi` emit a clean, dedicated OpenAPI 3.1 specification.
    def openapi_document : Azu::OpenAPI::Document
      cfg = AzuAuth.configure(Azu::Configuration.new)
      cfg.router.head_wrapping = false
      sdk_app = Azu::App.new(cfg)
      routes(cfg.router)
      document = Azu::OpenAPI.document(sdk_app, Azu::OpenAPI::Info.new("JoobQ Polyglot SDK Gateway API", @version, DESCRIPTION), [Azu::OpenAPI::Server.new(Handler::PREFIX)])
      describe_sdk_version!(document.root)
      ErrorCodes.describe!(document.root)
      document
    end

    alias Doc = Azu::OpenAPI

    SDK_HEADER_PARAMETER = Doc::Map{"name" => SdkVersion::HEADER, "in" => "header", "required" => false, "schema" => Doc::Map{"type" => "string"},
                                    "description" => "The calling SDK, <lang>/<X.Y.Z> (e.g. python/0.7.0). Optional: a call without it is served."}

    # The licence gate's 426 body: `{error: {code, jq_code, docs_url, message, details: {min, server, sdk}}}`.
    def self.sdk_too_old_response : Doc::Map
      text = Doc::Map{"type" => "string"}
      object = ->(properties : Doc::Map) { Doc::Map{"type" => "object", "properties" => properties}.as(Doc::Value) }
      details = object.call(Doc::Map{"min" => text, "server" => text, "sdk" => text})
      body = object.call(Doc::Map{"error" => object.call(Doc::Map{"code" => text}.merge(ErrorCodes.properties).merge(Doc::Map{"message" => text, "details" => details}))})
      Doc::Map{"description" => "sdk_too_old: the SDK is older than JOOBQUI_SDK_MIN_VERSION",
               "content"     => Doc::Map{"application/json" => Doc::Map{"schema" => body}}}
    end

    # The licence gate reads `X-JoobQ-SDK` on every SDK call (not this document) and, with `JOOBQUI_SDK_MIN_VERSION`
    # set, refuses an older SDK with 426: neither is an endpoint's contract, so both are added here.
    private def describe_sdk_version!(root : Doc::Map) : Nil
      components = root["components"].as(Doc::Map)
      responses = (components["responses"]? || Doc::Map.new).as(Doc::Map)
      responses["SdkTooOld"] = SdkGateway.sdk_too_old_response
      components["responses"] = responses
      too_old = Doc::Map{"$ref" => "#/components/responses/SdkTooOld"}
      root["paths"].as(Doc::Map).each do |path, item|
        next if path.ends_with?("/sdk/openapi.json")
        item.as(Doc::Map).each_value do |value|
          operation = value.as(Doc::Map)
          operation["parameters"] = (operation["parameters"]?.as?(Array(Doc::Value)) || [] of Doc::Value) + [SDK_HEADER_PARAMETER.as(Doc::Value)]
          operation["responses"].as(Doc::Map)["426"] = too_old
        end
      end
    end

    def routes(router : Azu::Router) : Nil
      router.endpoint(Endpoints::Sdk::OpenApiEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::EnqueueJobEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::EnqueueJobsEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::StartWorkflowEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::RegisterScheduleEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::RateLimitEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::CreateBatchEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::BatchStatusEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::SignalWorkflowEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::UpdateWorkflowEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::DescribeWorkflowEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::WorkflowResultEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::WorkflowHistoryEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::QueryWorkflowEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::UpsertWorkflowAttributesEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::RegisterBlueprintEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::RegisterWorkerEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::DeregisterWorkerEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::PollTasksEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::HeartbeatTaskEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::HeartbeatTasksEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::CompleteTaskEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::FailTaskEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::AckTasksEndpoint.new(self), prefix: Handler::PREFIX)
    end

    # Reserves one slot of a sliding-window rate limit (Pro). Answers whether the slot was granted and, if not, how
    # long until one frees up, so the caller can pace its own enqueues. 402 pro_required without a valid licence.
    def rate_limit(req : Endpoints::Sdk::RateLimitRequest, api_req : Request) : Views::SdkRateLimit
      Pro.permit! # a protection: it keeps working on a lapsed key
      permit = begin
        JoobQPro::RateLimiter.reserve(req.key, JoobQPro::RateLimit.new(req.limit, req.period_ms.milliseconds), @redis)
      rescue ex : JoobQPro::LicenseError
        raise Pro.refusal(ex)
      rescue ex : ArgumentError
        raise Invalid.new(ex.message.to_s)
      end
      Views::SdkRateLimit.new(permit.allowed, permit.retry_after_ms)
    end

    # Pro batches need a licence that covers them (402 pro_required otherwise).
    private def require_batches! : Nil
      Pro.require!
      return if JoobQPro::Licensing.feature_available?("batches")
      raise ProRequired.new("This JoobQ Pro licence does not cover batches. Get a key that does at https://app.joobq.io")
    end

    # Creates a Pro batch: validates every member and callback (all or nothing, as `enqueue_jobs`), then writes the
    # record and the members (`SdkBatches#create`). A member may not set `unique_key`: one deduplicated would never
    # finish, and neither would its batch. A callback is written when the batch reaches its point, by the script that
    # counts the outcome, so it may not seal fields (it waits in the record, in plain text), be unique (the script
    # takes no lock) or be delayed (it runs when the batch gets there).
    def create_batch(req : Endpoints::Sdk::CreateBatchRequest, api_req : Request) : Views::SdkBatchCreated
      require_batches!
      unless 1 <= req.jobs.size <= SdkBatches::MAX_MEMBERS
        raise Invalid.new("jobs must hold 1 to #{SdkBatches::MAX_MEMBERS} jobs")
      end
      if (text = req.description) && text.size > 500
        raise Invalid.new("description must be at most 500 characters")
      end
      req.jobs.each_with_index do |job, index|
        if job.unique_key.try(&.strip.presence)
          raise BatchMemberUnique.new("jobs[#{index}]: a batch member may not set unique_key (a deduplicated member would never finish)")
        end
        begin
          job.errors
          SdkGateway.refuse_engine_queue!(job.queue)
          guard_unique_mode(job)
        rescue ex : Invalid
          raise Invalid.new("jobs[#{index}]: #{ex.message}")
        end
      end
      req.callbacks.each do |kind, cb|
        begin
          cb.errors
          SdkGateway.refuse_engine_queue!(cb.queue)
          guard_unique_mode(cb)
          raise Invalid.new("a callback may not set encrypt_fields") unless cb.encrypt_fields.empty?
          raise Invalid.new("a callback may not set unique_key") if cb.unique_key.try(&.strip.presence)
          raise Invalid.new("a callback may not set unique_mode") unless cb.unique_mode == "while_locked"
          raise Invalid.new("a callback may not set delay_ms (it runs when the batch gets there)") unless cb.delay_ms == 0
          raise Invalid.new("a callback may not set run_at_ms (it runs when the batch gets there)") if cb.run_at_ms
          queue_type = @redis.type(JoobQ::Keys.queue(cb.queue))
          raise Invalid.new("queue #{cb.queue} names a Redis key that is not a queue") unless queue_type.in?("none", "list")
        rescue ex : Invalid
          raise Invalid.new("#{kind}: #{ex.message}")
        end
      end
      members = req.jobs.map { |job| {job, job_id(job)} }
      if members.map(&.[1]).uniq!.size != members.size
        raise Invalid.new("jobs: two members have the same jid")
      end
      id = UUID.random.to_s
      queues = req.jobs.map(&.queue).uniq!
      api_req.audit("sdk.batch.create", "batch #{id}", "#{req.jobs.size} jobs; queues #{Api.clean(queues.first(5).join(", "), 200)}#{queues.size > 5 ? ", ..." : ""}")
      @batches.create(id, req, members)
    end

    # A Pro batch's progress; 404 for an id that is not a UUID or an unknown batch. A read: it writes nothing.
    def batch_status(id : String) : Views::SdkBatchStatus
      require_batches!
      not_found = NotFound.new("Batch #{Api.clean(id, 64).inspect} does not exist")
      raise not_found unless SdkBatches.normalize(id)
      @batches.status(id) || raise not_found
    end

    # Counts a batch member that just ended (`completed` or `dead`) in its batch. Raises when Redis does: the caller keeps
    # the job's outcome retryable, and the count is idempotent (a jid counts once). No licence check: a batch created
    # under a licence still counts its members and fires its callbacks if the licence lapses before it finishes.
    private def count_in_batch(doc : Hash(String, JSON::Any)?, outcome : String) : Nil
      return unless doc
      batch_id = doc["batch_id"]?.try(&.as_s?) || return
      jid = doc["jid"]?.try(&.as_s?) || return
      @batches.record(batch_id, jid, outcome)
    end

    # Validates `unique_mode` and gates the two release modes behind a Pro licence (basic `while_locked` dedup is Core).
    private def guard_unique_mode(req : Endpoints::Sdk::EnqueueJobRequest) : Nil
      unless Endpoints::Sdk::EnqueueJobRequest::UNIQUE_MODES.includes?(req.unique_mode)
        raise Invalid.new("unique_mode must be one of: #{Endpoints::Sdk::EnqueueJobRequest::UNIQUE_MODES.join(", ")}")
      end
      Pro.permit! if req.unique_key.try(&.strip.presence) && req.unique_mode != "while_locked"
    end

    def enqueue_job(req : Endpoints::Sdk::EnqueueJobRequest, api_req : Request) : Views::SdkJobEnqueued
      SdkGateway.refuse_engine_queue!(req.queue)
      guard_unique_mode(req)
      jid = job_id(req)
      api_req.audit("sdk.job.enqueue", "queue #{Api.clean(req.queue, 80)}", "jid #{Api.clean(jid, 64)}")
      written = @writer.store_jobs([{req, jid}])
      written.views[0]
    end

    # Enqueues up to MAX_ENQUEUE_BATCH jobs in one call, each as `POST /sdk/jobs` would (sealed fields sealed here, a
    # delay parks it, a known `unique_key` answers `deduplicated`). One invalid job refuses the whole batch, naming it;
    # the batch is one audit row.
    def enqueue_jobs(req : Endpoints::Sdk::EnqueueJobsRequest, api_req : Request) : Views::SdkJobsEnqueued
      raise Invalid.new("jobs must hold 1 to #{MAX_ENQUEUE_BATCH} jobs") unless 1 <= req.jobs.size <= MAX_ENQUEUE_BATCH
      req.jobs.each_with_index do |job, index|
        begin
          job.errors
          SdkGateway.refuse_engine_queue!(job.queue)
          guard_unique_mode(job)
        rescue ex : Invalid
          raise Invalid.new("jobs[#{index}]: #{ex.message}")
        end
      end
      queues = req.jobs.map(&.queue).uniq!
      api_req.audit("sdk.job.enqueue_batch", "#{req.jobs.size} jobs", "queues #{Api.clean(queues.first(5).join(", "), 200)}#{queues.size > 5 ? ", ..." : ""}")
      written = @writer.store_jobs(req.jobs.map { |job| {job, job_id(job)} })
      Views::SdkJobsEnqueued.new(written.views)
    end

    private def job_id(req : Endpoints::Sdk::EnqueueJobRequest) : String
      req.jid.try(&.strip.presence) || UUID.random.to_s
    end

    def start_workflow(req : Endpoints::Sdk::StartWorkflowRequest, api_req : Request) : Views::SdkWorkflowStarted
      # Starting a workflow run drives the joobq-pro engine, a Pro feature: fail closed (402) before auditing a start
      # that cannot happen.
      engine = client!
      wf_id = req.id.try(&.strip.presence) || UUID.random.to_s
      raise Invalid.new("Invalid workflow id") unless JoobQPro::Workflows::Definition.valid_id?(wf_id)
      api_req.audit("sdk.workflow.start", "workflow #{Api.clean(req.name, 80)}", "id #{Api.clean(wf_id, 64)}")

      # The engine conducts the run of the newest definition: its first step can be claimed the moment the run exists,
      # so the context its steps carry is stored first (set only if absent: a repeated start never changes a live run's
      # context). Builds do not apply to an SDK workflow (its steps go to its task queue), so that is refused first too.
      if @workflows.latest_definition(req.name).try(&.task_queue)
        raise Invalid.new("an SDK workflow runs on its task queue; builds do not apply") if req.build
        remember_context(wf_id, req.context)
      end
      begin
        id, created = engine.try_start(req.name, req.input, id: wf_id, search_attributes: req.search_attributes, build: req.build)
      rescue ex : ArgumentError | KeyError | JoobQPro::Workflows::BuildError # an invalid id, an unregistered name
        raise Invalid.new(Api.engine_message(ex))
      end
      Views::SdkWorkflowStarted.new(id, created, "running")
    end

    # The context a run of an SDK workflow was started with, handed to every step of it (the engine
    # keeps only the input). Kept for CONTEXT_TTL after the last step read it.
    CONTEXT_PREFIX = "joobqui:sdk:wf_context:"
    CONTEXT_TTL    = 90.days

    private def remember_context(id : String, context : Hash(String, JSON::Any)) : Nil
      return if context.empty?
      @redis.set(CONTEXT_PREFIX + id, context.to_json, ex: CONTEXT_TTL.total_seconds.to_i, nx: true)
    end

    # The context a run's steps see: the one it was started with, else (a run the engine started: a continued run or a
    # child) that of the first run of its chain, else its parent's, up the tree.
    # The answer is written for the run itself (even an empty one), so the climb happens once per run, not per step.
    private def run_context(id : String, state : JoobQPro::Workflows::State?) : Hash(String, JSON::Any)
      if found = stored_context(id)
        return found
      end
      found = inherited_context(state)
      @redis.set(CONTEXT_PREFIX + id, found.to_json, ex: CONTEXT_TTL.total_seconds.to_i, nx: true)
      found
    end

    private def inherited_context(state : JoobQPro::Workflows::State?) : Hash(String, JSON::Any)
      MAX_CONTEXT_HOPS.times do
        state || break
        root = state.root_id
        if !root.empty? && root != state.workflow_id && (found = stored_context(root))
          return found
        end
        parent = state.parent_id || break
        if found = stored_context(parent)
          return found
        end
        state = @workflows.load(parent).try(&.[0])
      end
      {} of String => JSON::Any
    end

    # The stored context of a run: nil when none was stored (a run the engine started), `{}` for one that has none.
    private def stored_context(id : String) : Hash(String, JSON::Any)?
      raw = @redis.get(CONTEXT_PREFIX + id) || return
      @redis.expire(CONTEXT_PREFIX + id, CONTEXT_TTL.total_seconds.to_i)
      JSON.parse(raw).as_h? || {} of String => JSON::Any
    rescue JSON::ParseException
      {} of String => JSON::Any
    end

    MAX_CONTEXT_HOPS = 8

    # An SDK workflow's definition, compiled from its blueprint (`SdkBlueprints.compile`).
    private def compiled(name : String, blueprint : JSON::Any, blueprint_hash : String) : JoobQPro::Workflows::Definition
      latest = @workflows.latest_definition(name)
      SdkBlueprints.compile(blueprint, latest.try { |old| old.version + 1 } || 1, blueprint_hash)
    end

    # A lease of a step the engine sent to a definition's task queue (`wf_activities:<queue>`, or `<namespace>.` before
    # it), settled through `RemoteActivities` with the job as the engine queued it (the lease keeps it; nothing the
    # worker sends replaces it).
    private def engine_step?(lease : StoredLease) : Bool
      JoobQPro::Workflows::Namespace.engine_queue?(lease.queue)
    end

    # The engine's activity lists (`wf_activities`, `wf_activities:<q>`, `wf_activities~<set>`, and the same behind a
    # named namespace's `<ns>.`) are not SDK queues: a job written there would be read as an engine step, and polling
    # one would take Crystal workers' steps. The name is judged by joobq-pro's own predicate.
    def self.refuse_engine_queue!(queue : String) : Nil
      return unless JoobQPro::Workflows::Namespace.engine_queue?(queue)
      raise Invalid.new("Queue #{Api.clean(queue, 80).inspect} is reserved for the workflow engine")
    end

    private def engine_job(lease : StoredLease) : JoobQPro::Workflows::ActivityJob
      JoobQPro::Workflows::ActivityJob.from_json(lease.raw_job)
    end

    # Registers a code-declared schedule, idempotent by name (re-registering the same name replaces it, like a
    # blueprint). A `job` schedule is stored for the schedule runner to fire; a `workflow` schedule is created in the
    # engine, whose scheduler starts runs (the engine then sends their steps to the blueprint's task queue). Editing, pausing
    # and deleting a schedule remain admin-only in JoobQUI's own API; this route only registers.
    def register_schedule(req : Endpoints::Sdk::RegisterScheduleRequest, api_req : Request) : Views::SdkScheduleRegistered
      name = req.name.strip
      raise Invalid.new("name is required") if name.empty?
      cron, seconds = schedule_timing(req)
      note = api_req.audit("sdk.schedule.register", "schedule #{Api.clean(name, 80)}", "kind #{Api.clean(req.kind, 16)}")

      case req.kind
      when "job"
        queue = req.queue.try(&.strip.presence) || raise Invalid.new("a job schedule needs a queue")
        SdkGateway.refuse_engine_queue!(queue)
        job_type = req.job_type.try(&.strip.presence) || raise Invalid.new("a job schedule needs a job_type")
        entry = JoobQUI::Schedules::SdkStore::Entry.new(
          name: name, kind: "job", cron: cron, interval_seconds: seconds, timezone: req.timezone, queue: queue,
          job_type: job_type, payload: req.payload, max_retries: req.max_retries, encrypt_fields: req.encrypt_fields,
          unique_key: req.unique_key.try(&.strip.presence))
        created = @schedule_store.register(entry)
        note.detail = "job #{created ? "registered" : "updated"}"
        Views::SdkScheduleRegistered.new(name, name, "job", created)
      when "workflow"
        workflow = req.workflow.try(&.strip.presence) || raise Invalid.new("a workflow schedule needs a workflow")
        created = register_workflow_schedule(name, workflow, cron, seconds, req)
        note.detail = "workflow #{created ? "registered" : "updated"}"
        Views::SdkScheduleRegistered.new(name, name, "workflow", created)
      else
        raise Invalid.new("kind must be 'job' or 'workflow'")
      end
    end

    # Exactly one of cron or every; returns `{cron, interval_seconds}`.
    private def schedule_timing(req : Endpoints::Sdk::RegisterScheduleRequest) : {String?, Int64?}
      cron = req.cron.try(&.strip.presence)
      every = req.every.try(&.strip.presence)
      raise Invalid.new("a schedule needs exactly one of cron or every") unless cron.nil? ^ every.nil?
      if every
        seconds = begin
          JoobQUI::Schedules::Catalog.interval_seconds(every)
        rescue ex
          raise Invalid.new(ex.message.to_s)
        end
        raise Invalid.new("interval must be at least 1 second") if seconds < 1
        {nil, seconds}
      else
        {cron, nil}
      end
    end

    # Creates or updates the engine workflow schedule; true when it was new.
    private def register_workflow_schedule(name : String, workflow : String, cron : String?, seconds : Int64?, req : Endpoints::Sdk::RegisterScheduleRequest) : Bool
      # Workflow schedules run on the joobq-pro engine, a Pro feature: a deployment with no valid Pro licence has no
      # engine schedule store, so answer 402 before writing anything.
      Pro.require!
      schedules = @workflow_schedules || raise Unavailable.new("Workflow schedules are not available on this deployment")
      @schedule_store.register(JoobQUI::Schedules::SdkStore::Entry.new(
        name: name, kind: "workflow", cron: cron, interval_seconds: seconds, timezone: req.timezone,
        workflow: workflow))
      interval_ms = seconds.try { |s| s * 1_000_i64 }
      begin
        if existing = schedules.get(name)
          existing.workflow = workflow
          existing.cron = cron
          existing.interval_ms = interval_ms
          existing.timezone = req.timezone
          existing.input = req.input
          schedules.update(existing)
          false
        else
          schedules.create(JoobQPro::Workflows::Schedule.new(name, workflow, cron: cron, interval_ms: interval_ms,
            timezone: req.timezone, input: req.input))
          true
        end
      rescue ex : JoobQPro::Workflows::ScheduleError
        raise Invalid.new(Api.engine_message(ex))
      end
    end

    def signal_workflow(id : String, req : Endpoints::Sdk::SignalWorkflowRequest, api_req : Request) : Views::SdkWorkflowSignaled
      engine = client! # signalling a run drives the engine (Pro); fail closed before auditing
      api_req.audit("sdk.workflow.signal", "workflow #{Api.clean(id, 80)}", "signal #{Api.clean(req.name, 64)}")
      accepted = engine.signal(id, req.name, req.payload)
      Views::SdkWorkflowSignaled.new(id, accepted)
    rescue JoobQPro::Workflows::WorkflowNotFound
      raise NotFound.new("Workflow #{id.inspect} was not found")
    end

    # Sends an update to a run's update handler and waits up to `wait_ms` for its outcome: `{outcome, 200}`, or the
    # accepted outcome and 202 when the handler has not answered in time (the console's update route, same rules).
    def update_workflow(id : String, req : Endpoints::Sdk::UpdateWorkflowRequest, api_req : Request) : {Views::UpdateOutcome, Int32}
      lifecycle = @workflow_lifecycle || raise ProRequired.new
      if (ms = req.wait_ms) && !(100_i64..30_000_i64).includes?(ms)
        raise Invalid.new("wait_ms must be from 100 to 30000")
      end
      if given = req.update_id
        unless (1..64).includes?(given.size) && JoobQPro::Workflows::Definition.valid_id?(given)
          raise Invalid.new("update_id must be 1 to 64 letters, digits, _ or -")
        end
      end
      raise Invalid.new("name must be letters, digits, _ or -") unless JoobQPro::Workflows::Definition.valid_id?(req.name)
      wait = req.wait_ms.try { |ms| JSON::Any.new(ms) }
      lifecycle.update(id, req.name, req.update_id, req.input, wait, api_req)
    end

    MAX_RESULT_WAIT_MS = 25_000
    RESULT_POLL        = 200.milliseconds

    # The client read surface reuses the console's workflow resources, so 404s and payload masking are the same; both
    # exist only with a Pro licence (402 otherwise).
    private def workflow_reads! : Workflows
      @workflow_reads || raise ProRequired.new
    end

    def describe_workflow(id : String) : Views::SdkWorkflowRun
      SdkGateway.run_view(workflow_reads!.detail(id))
    end

    # The run at the end of `id`'s continue-as-new chain, re-read every RESULT_POLL until it closes or `wait_ms` passes.
    def workflow_result(id : String, wait_text : String?) : Views::SdkWorkflowRun
      reads = workflow_reads!
      wait_ms = wait_text.presence.try(&.to_i?) || (wait_text.presence ? -1 : 0)
      raise Invalid.new("wait_ms must be between 0 and #{MAX_RESULT_WAIT_MS}") unless (0..MAX_RESULT_WAIT_MS).includes?(wait_ms)
      deadline = Time.instant + wait_ms.milliseconds
      loop do
        view = SdkGateway.run_view(reads.detail(EngineErrors.translate { client!.current_run(id) }))
        left = deadline - Time.instant
        return view if view.closed || left <= Time::Span.zero
        sleep({left, RESULT_POLL}.min)
      end
    end

    def workflow_history(id : String, api_req : Request) : Views::Items(JoobQPro::Workflows::HistoryEvent)
      workflow_reads!.history(id, api_req)
    end

    def query_workflow(id : String, name : String) : Views::QueryResult
      reads = workflow_reads!
      reads.known!(id)
      Views::QueryResult.new(reads.query(id, name))
    end

    def upsert_workflow_attributes(id : String, set : JSON::Any?, remove : JSON::Any?, api_req : Request) : Views::AttributesChanged
      routes = @attribute_routes || raise ProRequired.new
      routes.upsert(id, set, remove, api_req)
    end

    OPEN_STATUSES = {"pending", "running"}

    def self.run_view(detail : Views::WorkflowDetail) : Views::SdkWorkflowRun
      Views::SdkWorkflowRun.new(detail.id, detail.name, detail.status, !OPEN_STATUSES.includes?(detail.status), detail.run,
        detail.started_at, detail.closed_at, detail.continued_to, detail.output, detail.failure, detail.attributes, detail.queries)
    end

    # A worker's blueprint (its workflow's structure and queries). A new content hash is compiled into an engine definition
    # of its own, so the runs started from then on are conducted by it; a known one changes nothing.
    def register_blueprint(req : Endpoints::Sdk::RegisterBlueprintRequest, api_req : Request) : Views::SdkBlueprintRegistered
      client! # a blueprint registers a workflow definition with the engine (Pro); fail closed before auditing
      name = req.name.strip
      note = api_req.audit("sdk.blueprint.register", "workflow #{Api.clean(name, 80)}")
      latest = @workflows.latest_definition(name)
      if latest && !@blueprints.owns?(name, latest.hash_id)
        raise Conflict.new("Workflow #{name.inspect} is defined by a Crystal worker; an SDK blueprint cannot replace it")
      end

      record, created = @blueprints.register(name, req.sdk_language, req.blueprint,
        ->(wf_name : String, blueprint : String, normal : JSON::Any) { compiled(wf_name, normal, blueprint) },
        ->(definition : JoobQPro::Workflows::Definition) { client!.register(definition); nil })
      note.detail = "blueprint #{record.blueprint_hash} #{created ? "registered" : "already known"}"
      Views::SdkBlueprintRegistered.new(name, record.blueprint_hash, created, record.def_hash)
    end

    def register_worker(req : Endpoints::Sdk::RegisterWorkerRequest) : Views::SdkWorkerRegistered
      lang = req.sdk_language.strip.downcase
      raise Invalid.new("task_queues must not be empty") if req.task_queues.empty?
      # Long-poll is the only delivery: a poll waiting on a queue wakes the moment a task lands (pub/sub), as a JoobQ
      # worker blocked in BLMOVE does, so there is no HTTP push (templates/sdks/CONTRACT.md, "Worker loop").
      unless req.delivery_mode == "poll"
        raise Invalid.new("delivery_mode must be 'poll': workers long-poll POST /sdk/tasks/poll (push delivery is not supported)")
      end

      now = Time.utc.to_unix_ms
      info = JoobQ::WorkerInfo.new(
        id: req.worker_id,
        host: Api.clean(req.host, 120),
        pid: req.pid,
        version: Api.clean(req.sdk_version, 40),
        started_at: now,
        status: "running",
        queues: req.task_queues.map { |q| Api.clean(q, 128) },
        concurrency: req.concurrency,
        fibers_active: req.active_leases,
        rss_kb: req.rss_kb,
        cpu_pct: req.cpu_pct,
        last_heartbeat: now,
        sdk_language: SUPPORTED_LANGUAGES.includes?(lang) ? lang : Api.clean(lang, 32),
        sdk_version: Api.clean(req.sdk_version, 40),
        service_name: req.service_name.try { |s| Api.clean(s, 100) },
        team: req.team.try { |t| Api.clean(t, 100) },
        active_leases: req.active_leases,
        poll_latency_ms: req.poll_latency_ms,
        delivery_mode: req.delivery_mode
      )
      ttl_sec = JoobQ::WorkerRegistry::TTL.total_seconds.to_i
      @redis.pipelined do |pipe|
        pipe.set(JoobQ::WorkerRegistry::PREFIX + req.worker_id, info.to_json, ex: ttl_sec)
        pipe.zadd(JoobQ::WorkerRegistry::INDEX, now, req.worker_id)
      end
      Views::SdkWorkerRegistered.new(req.worker_id, "running", JoobQ::WorkerRegistry::TTL.total_milliseconds.to_i64)
    end

    def deregister_worker(worker_id : String) : Views::SdkWorkerRegistered
      @redis.pipelined do |pipe|
        pipe.del(JoobQ::WorkerRegistry::PREFIX + worker_id)
        pipe.zrem(JoobQ::WorkerRegistry::INDEX, worker_id)
      end
      Views::SdkWorkerRegistered.new(worker_id, "stopped", 0_i64)
    end

    def poll_tasks(req : Endpoints::Sdk::PollTasksRequest, present : -> Bool = -> { true }) : Views::SdkPollResponse
      raise Invalid.new("task_queues must not be empty") if req.task_queues.empty?
      req.task_queues.each { |queue| SdkGateway.refuse_engine_queue!(queue) }

      return Views::SdkPollResponse.new(claim_or_wait(req, present)).tap { |res| touch_worker(req.worker_id, res.tasks.size) }
    end

    # Claims what is there; with none and a `timeout_ms`, waits until a task arrives on one of the queues (the notifier
    # wakes it) or the time is up, looking at Redis every FALLBACK_CHECK as well. The waiter is registered before the
    # first claim, so a task that arrives between the claim and the wait is not missed.
    # `present`: whether the polling client is still connected. A long poll asks before each claim, so a worker that died
    # while it waited is not handed tasks it will never run (they would wait for their lease to expire).
    private def claim_or_wait(req : Endpoints::Sdk::PollTasksRequest, present : -> Bool) : Array(Views::SdkLeasedTask)
      return claim_tasks(req.worker_id, req.task_queues, req.max_tasks, req.lease_ttl_ms) unless req.timeout_ms > 0

      deadline = Time.instant + req.timeout_ms.milliseconds
      waiter = @notifier.register(req.task_queues)
      begin
        waited = false
        loop do
          # only after a wait: a client that half-closed its end still gets the first claim, and is not answered at once
          return [] of Views::SdkLeasedTask if waited && !present.call
          tasks = claim_tasks(req.worker_id, req.task_queues, req.max_tasks, req.lease_ttl_ms)
          left = deadline - Time.instant
          return tasks unless tasks.empty? && left > Time::Span.zero
          waiter.wait({left, FALLBACK_CHECK}.min)
          waited = true
        end
      ensure
        @notifier.unregister(waiter)
      end
    end

    def heartbeat_task(token : String, req : Endpoints::Sdk::HeartbeatTaskRequest) : Views::SdkHeartbeatResponse
      # A call for one lease is the handler's own `ctx.heartbeat()` (the batch is the worker's lease renewal): only it
      # pushes an engine step's `heartbeat_ms` deadline back. The task says its `heartbeat_ms`, so the SDK beats in time.
      renew_lease(token, req.worker_id, req.lease_ttl_ms, beat: true).tap { touch_worker(req.worker_id) }
    end

    # Renews every lease a worker names in one call (each as `POST /sdk/tasks/:token/heartbeat` would). A lease that is
    # gone or someone else's is reported in its own item; the others are renewed.
    def heartbeat_tasks(req : Endpoints::Sdk::HeartbeatTasksRequest) : Views::SdkHeartbeatsResponse
      raise Invalid.new("leases must hold at most #{MAX_HEARTBEAT_BATCH} leases") if req.leases.size > MAX_HEARTBEAT_BATCH
      answers = req.leases.map do |item|
        begin
          renewed = renew_lease(item.token, req.worker_id, req.lease_ttl_ms)
          Views::SdkLeaseRenewal.new(item.token, renewed.cancel_requested, renewed.lease_until_ms, nil)
        rescue ex : Error
          Views::SdkLeaseRenewal.new(item.token, false, 0_i64, Views::SdkItemError.from(ex))
        end
      end
      touch_worker(req.worker_id)
      Views::SdkHeartbeatsResponse.new(answers)
    end

    private def renew_lease(token : String, worker_id : String, lease_ttl_ms : Int64, beat : Bool = false) : Views::SdkHeartbeatResponse
      lease = load_lease(token, worker_id)
      now = Time.utc.to_unix_ms
      until_ms = now + lease_ttl_ms
      # A job's timeout_ms: the lease is not extended past it (the reaper then fails the run as JobTimeout), and the
      # handler is told to stop through cancel_requested.
      out_of_time = false
      if deadline = lease.run_deadline_ms
        out_of_time = now >= deadline
        until_ms = Math.min(until_ms, Math.max(deadline, now))
      end
      updated = StoredLease.new(
        lease.lease_token, lease.worker_id, lease.kind, lease.id, lease.queue, lease.name,
        lease.attempt, lease.max_retries, lease.raw_job, lease.workflow_id, lease.step_id,
        lease.started_at, until_ms, lease.run_deadline_ms
      )
      @redis.pipelined do |pipe|
        pipe.set(LEASE_PREFIX + token, updated.to_json, px: lease_ttl_ms + LEASE_GRACE_MS)
        pipe.zadd(LEASES, until_ms, token, xx: true)
        # The queue's running count expires 300 s after the last claim. A queue at its limit claims nothing, so without
        # this a job longer than that let the count vanish and the limit stop holding.
        pipe.expire(ACTIVE_PREFIX + lease.queue, 300)
      end
      if engine_step?(lease) # says whether the run or its scope stopped; a beat also pushes `heartbeat_ms` back
        return Views::SdkHeartbeatResponse.new(engine_heartbeat(engine_job(lease), beat), until_ms)
      end
      Views::SdkHeartbeatResponse.new(out_of_time, until_ms)
    end

    # Settles up to MAX_ACK_BATCH leases of one worker in one call. Each item is settled as its single-task route would
    # settle it (`complete` or `fail`) and gets its own answer: a lease that is gone,
    # someone else's or an item that does not fit fails that item only.
    def ack_tasks(req : Endpoints::Sdk::AckTasksRequest) : Views::SdkAckResponse
      raise Invalid.new("items must hold 1 to #{MAX_ACK_BATCH} outcomes") unless 1 <= req.items.size <= MAX_ACK_BATCH
      settled = 0
      results = req.items.map do |item|
        begin
          outcome = settle(item, req.worker_id)
          settled += 1
          Views::SdkAckResult.new(item.token, outcome.status, nil)
        rescue ex : Error
          Views::SdkAckResult.new(item.token, "error", Views::SdkItemError.from(ex))
        end
      end
      touch_worker(req.worker_id, -settled) if settled > 0
      Views::SdkAckResponse.new(results)
    end

    private def settle(item : Endpoints::Sdk::AckItem, worker_id : String) : Views::SdkTaskOutcome
      case item.outcome
      when "complete"
        complete_task(item.token, item.complete_request(worker_id), touch: false)
      when "fail"
        fail_task(item.token, item.fail_request(worker_id), touch: false)
      else
        raise Invalid.new("outcome must be 'complete' or 'fail'")
      end
    end

    def complete_task(token : String, req : Endpoints::Sdk::CompleteTaskRequest, touch : Bool = true) : Views::SdkTaskOutcome
      lease = load_lease(token, req.worker_id)
      now = Time.utc.to_unix_ms
      if engine_step?(lease)
        claim_lease!(lease)
        recorded = restoring_lease(lease) { JoobQPro::Workflows::RemoteActivities.complete(engine_job(lease), req.output, store: @workflows) }
        return settle_engine_step(lease, token, recorded ? "completed" : "stale", now, touch)
      end
      claim_lease!(lease)
      doc = JSON.parse(lease.raw_job).as_h? rescue nil
      # A Pro batch member is counted before its lease ends: if that fails the lease is put back, so the worker's retry
      # of this call counts it (once) instead of a 404.
      restoring_lease(lease) { count_in_batch(doc, SdkBatches::COMPLETED); true }

      duration_sec = Math.max(0.001, (now - lease.started_at) / 1000.0)
      @redis.pipelined do |pipe|
        pipe.hincrby(JoobQ::Keys.stat("processed"), lease.queue, 1)
        pipe.hincrby(JoobQ::Latency::KEY, "#{lease.queue}|#{JoobQ::Latency.bucket(duration_sec)}", 1)
      end
      release_lease(lease)
      # `until_executed`: the uniqueness lock is held until the job completes successfully, then released here so an
      # identical job can be enqueued again. Owner-checked.
      if doc && doc["unique_mode"]?.try(&.as_s?) == "until_executed"
        if (lk = doc["unique_lock"]?.try(&.as_s?)) && (owner = doc["jid"]?.try(&.as_s?))
          SdkJobWriter.release_unique(@redis, lk, owner)
        end
      end
      touch_worker(lease.worker_id, -1) if touch
      JoobQ::Events.emit("job.completed") { {jid: lease.id, queue: lease.queue, type: lease.name, duration_ms: now - lease.started_at, worker_id: lease.worker_id} }
      Views::SdkTaskOutcome.new(token, "completed")
    end

    # Records an engine step's outcome; when that fails (Redis), the lease `claim_lease!` took is put back, so the
    # worker's retry of the same call finds it instead of a 404 (and the step is not run again for nothing).
    private def restoring_lease(lease : StoredLease, & : -> Bool) : Bool
      yield
    rescue ex
      @redis.zadd(LEASES, lease.lease_until_ms, lease.lease_token) rescue nil
      raise ex
    end

    # The engine's answer to a renewal of a step's lease: whether to stop. Only a beat (the handler's `ctx.heartbeat()`)
    # is a heartbeat to the engine; the worker's own lease renewals are not, or `heartbeat_ms` could never fire.
    private def engine_heartbeat(job : JoobQPro::Workflows::ActivityJob, beat : Bool) : Bool
      return JoobQPro::Workflows::RemoteActivities.heartbeat(job, store: @workflows) if beat
      JoobQPro::Workflows::ActivityContext.new(job.workflow_id, job.step_id, job.attempt, job.heartbeat_ms,
        job.build_set, job.build_id, store: @workflows).cancel_requested?
    end

    # Ends the lease of an engine step whose outcome went to the engine: "stale" when the engine no longer waited for
    # that attempt (it timed out, or the run moved on) and dropped it.
    private def settle_engine_step(lease : StoredLease, token : String, status : String, now : Int64, touch : Bool) : Views::SdkTaskOutcome
      duration_sec = Math.max(0.001, (now - lease.started_at) / 1000.0)
      @redis.pipelined do |pipe|
        pipe.hincrby(JoobQ::Keys.stat("processed"), lease.queue, 1)
        pipe.hincrby(JoobQ::Latency::KEY, "#{lease.queue}|#{JoobQ::Latency.bucket(duration_sec)}", 1)
      end
      release_lease(lease)
      touch_worker(lease.worker_id, -1) if touch
      Views::SdkTaskOutcome.new(token, status)
    end

    def fail_task(token : String, req : Endpoints::Sdk::FailTaskRequest, touch : Bool = true) : Views::SdkTaskOutcome
      lease = load_lease(token, req.worker_id)
      claim_lease!(lease)
      now = Time.utc.to_unix_ms
      error_obj = {
        "type"           => JSON::Any.new(Api.clean(req.error_class, 200)),
        "message"        => JSON::Any.new(Api.clean(req.error_message, 4000)),
        "retryable"      => JSON::Any.new(req.retryable),
        "sdk_language"   => JSON::Any.new(Api.clean(req.sdk_language.downcase, 32)),
        "stack_frames"   => JSON.parse(req.stack_frames.to_json),
        "raw_stacktrace" => JSON::Any.new(req.raw_stacktrace.try { |t| Api.clean(t, 4000) }),
      }
      error_any = JSON::Any.new(error_obj)

      if engine_step?(lease)
        # The engine applies the step's retry policy (and compensation): `retryable: false` ends it at once.
        recorded = restoring_lease(lease) do
          JoobQPro::Workflows::ActivityRunner.finish(@workflows, engine_job(lease),
            JoobQPro::Workflows::EventType::StepFailed, type: error_obj["type"].as_s, message: error_obj["message"].as_s,
            retryable: req.retryable, sdk_language: error_obj["sdk_language"].as_s, stack_frames: error_obj["stack_frames"],
            raw_stacktrace: error_obj["raw_stacktrace"])
        end
        return settle_engine_step(lease, token, recorded ? "failed" : "stale", now, touch)
      end

      # A job: retried with backoff while it has retries left, else dead-lettered.
      parsed = JSON.parse(lease.raw_job).as_h? || {} of String => JSON::Any
      remaining = (parsed["retries"]?.try(&.as_i?) || 0) - 1
      parsed["error"] = error_any
      if req.retryable && remaining >= 0
        parsed["retries"] = JSON::Any.new(remaining.to_i64)
        parsed["status"] = JSON::Any.new("retrying")
        reenqueue_with_backoff(parsed, lease.queue, lease.attempt, now)
        outcome_status = "retrying"
      else
        # counted before the dead letter, with the lease put back on failure: the retry counts it once and adds one entry
        restoring_lease(lease) { count_in_batch(parsed, SdkBatches::DEAD); true }
        parsed["retries"] = JSON::Any.new(0_i64)
        parsed["status"] = JSON::Any.new("dead")
        JoobQ::DeadLetterQueue.add(@redis, now, [JSON::Any.new(parsed).to_json])
        outcome_status = "dead"
      end

      release_lease(lease)
      touch_worker(lease.worker_id, -1) if touch
      JoobQ::Events.emit(outcome_status == "dead" ? "job.dead" : "job.failed") { {jid: lease.id, queue: lease.queue, type: lease.name, error: req.error_message, worker_id: lease.worker_id} }
      Views::SdkTaskOutcome.new(token, outcome_status)
    end

    # Starts the fiber that promotes due delayed jobs and queues again the tasks whose lease passed. Every instance runs
    # one: each change is claimed atomically.
    def start : self
      return self if @sweeper_running
      @sweeper_running = true
      @notifier.start
      spawn(name: "sdk-gateway-sweeper") do
        while @sweeper_running
          begin
            sweep
          rescue ex
            Log.warn(exception: ex) { "SDK gateway sweep failed" }
          end
          sleep SWEEP_EVERY
        end
        @sweeper_done.send(nil)
      end
      self
    end

    def stop : Nil
      return unless @sweeper_running
      @sweeper_running = false
      @notifier.stop
      select
      when @sweeper_done.receive
      when timeout(5.seconds)
      end
    end

    def sweep(now : Int64 = Time.utc.to_unix_ms) : Nil
      promoted = @store.promote_due_jobs(Time.unix_ms(now), limit: 100)
      @notifier.notify(promoted.compact_map { |raw| JoobQ::SerializedJob.queue_name(raw) rescue nil }) unless promoted.empty?
      reap_expired_leases(now)
    end

    # Queues again (one retry used, attempt + 1) every task whose lease passed: its worker died or stopped renewing it.
    # A job with no retry left goes to the dead letter queue; an engine step's attempt is failed for the engine to retry.
    def reap_expired_leases(now : Int64 = Time.utc.to_unix_ms) : Int32
      reaped = 0
      @redis.zrangebyscore(LEASES, "-inf", now.to_s, limit: [0, 100]).each do |member|
        token = member.to_s
        next unless @redis.zrem(LEASES, token) == 1
        raw = @redis.get(LEASE_PREFIX + token)
        next unless raw
        lease = StoredLease.from_json(raw)
        begin
          requeue_expired(lease, now)
        rescue ex : ::Redis::Error | IO::Error | JoobQPro::Workflows::ConflictError
          # Not recorded (Redis, or the run too busy): keep the lease due, so the next sweep tries again.
          Log.warn(exception: ex) { "Could not end the expired lease of #{lease.id}; retrying" }
          @redis.zadd(LEASES, lease.lease_until_ms, token) rescue nil
          next
        end
        release_lease(lease)
        touch_worker(lease.worker_id, -1)
        reaped += 1
      end
      reaped
    end

    private def requeue_expired(lease : StoredLease, now : Int64) : Nil
      if engine_step?(lease)
        # The worker is gone: fail the attempt (retryable) and let the step's retry policy decide, as the engine does
        # for a Crystal worker that dies (its start-to-close deadline), only sooner.
        job = engine_job(lease) rescue nil
        return unless job # an entry the engine did not write: nothing to fail, the lease is dropped
        JoobQPro::Workflows::RemoteActivities.fail(job, LEASE_EXPIRED,
          "The lease of worker #{Api.clean(lease.worker_id, 200)} expired before the step finished", store: @workflows)
        return
      end
      doc = JSON.parse(lease.raw_job).as_h? || return
      remaining = (doc["retries"]?.try(&.as_i?) || 0) - 1
      timed_out = (deadline = lease.run_deadline_ms) && lease.lease_until_ms >= deadline
      error = {
        "type"         => JSON::Any.new(timed_out ? JOB_TIMEOUT : LEASE_EXPIRED),
        "message"      => JSON::Any.new(timed_out ? "The job ran longer than its timeout_ms (#{deadline.not_nil! - lease.started_at} ms)" : "The lease of worker #{Api.clean(lease.worker_id, 200)} expired before the task finished"),
        "retryable"    => JSON::Any.new(remaining >= 0),
        "sdk_language" => JSON::Any.new("gateway"),
      }
      doc["error"] = JSON::Any.new(error)
      if remaining >= 0
        doc["retries"] = JSON::Any.new(remaining.to_i64)
        doc["status"] = JSON::Any.new("retrying")
        @redis.rpush(JoobQ::Keys.queue(lease.queue), JSON::Any.new(doc).to_json)
        @notifier.notify(lease.queue)
      else
        count_in_batch(doc, SdkBatches::DEAD) # a Redis error keeps the lease due: the next sweep counts it (once)
        doc["retries"] = JSON::Any.new(0_i64)
        doc["status"] = JSON::Any.new("dead")
        JoobQ::DeadLetterQueue.add(@redis, now, [JSON::Any.new(doc).to_json])
      end
      Log.info { "Requeued task #{lease.id} of queue #{lease.queue}: lease of worker #{lease.worker_id} expired" }
    end

    # Longest a failed job waits before its retry (mirrors JoobQ's ExponentialBackoff cap of an hour).
    RETRY_MAX_DELAY_MS = 3_600_000_i64

    # Re-enqueues a failed SDK job through the delayed set with JoobQ's exponential backoff (2^attempt seconds,
    # capped at an hour), instead of straight back onto the queue, so a failing job does not hot-loop. The sweeper's
    # `promote_due_jobs` moves it back to its queue when the delay has passed and wakes the polls then.
    private def reenqueue_with_backoff(doc : Hash(String, JSON::Any), queue : String, attempt : Int32, now : Int64) : Nil
      delay_ms = retry_delay_ms(attempt)
      @redis.zadd(JoobQ::RedisStore::DELAYED_SET, now + delay_ms, JSON::Any.new(doc).to_json)
    end

    # The backoff for a failure of `attempt` (1-based), the same shape JoobQ's `ExponentialBackoff` uses.
    def retry_delay_ms(attempt : Int32) : Int64
      safe = attempt.clamp(0, 22)
      Math.min((2_i64 ** safe) * 1_000_i64, RETRY_MAX_DELAY_MS)
    end

    private def claim_tasks(worker_id : String, queues : Array(String), max_tasks : Int32, lease_ttl_ms : Int64) : Array(Views::SdkLeasedTask)
      claimed = [] of Views::SdkLeasedTask
      queues.each do |queue|
        break if claimed.size >= max_tasks
        # Operator controls in `/ui/` are strictly enforced here: paused queues and concurrency limits
        next if @store.paused?(queue)
        engine_list = JoobQPro::Workflows.task_queue_name(queue)
        if desired = @store.desired_concurrency(queue)
          # The queue's jobs and its workflow steps share its concurrency limit.
          active = {queue, engine_list}.sum { |list| @redis.get(ACTIVE_PREFIX + list).try(&.to_i?) || 0 }
          next if active >= desired[:count]
        end

        # The queue's configured rate (JoobQ `throttle_limit`): at most one claim per `period / limit`, cluster-wide.
        if throttle = queue_throttle(queue)
          # nothing to claim: do not spend a throttle slot on an empty queue (its jobs and its workflow steps alike)
          next if @redis.llen(JoobQ::Keys.queue(queue)) == 0 && @redis.llen(JoobQ::Keys.queue(engine_list)) == 0
          next unless throttle_slot_open?(queue, throttle)

          task = claim_one(worker_id, queue, lease_ttl_ms)
          task = claim_one(worker_id, engine_list, lease_ttl_ms) unless task.is_a?(Views::SdkLeasedTask)
          claimed << task if task.is_a?(Views::SdkLeasedTask)
          next # one task per poll from a throttled queue
        end

        # The queue's jobs, then the steps the engine sent to it as a workflow task queue (`wf_activities:<queue>`).
        {queue, engine_list}.each do |list|
          while claimed.size < max_tasks
            task = begin
              claim_one(worker_id, list, lease_ttl_ms)
            rescue ex : ::Redis::Error | IO::Error
              raise ex if claimed.empty? # nothing to hand out: the caller retries the poll
              Log.warn(exception: ex) { "Stopped claiming on #{list}; returning the #{claimed.size} task(s) claimed" }
              return claimed
            end
            # Nil: the list is empty or its head was malformed (left in processing); either way stop this list. False:
            # a stale engine step was dropped, look at the next one.
            break if task.nil?
            claimed << task if task.is_a?(Views::SdkLeasedTask)
          end
        end
      end
      claimed
    end

    # The queue's rate: from JoobQ's configuration, else the one an operator set (`QueueThrottles`), else nil.
    private def queue_throttle(queue : String) : NamedTuple(limit: Int32, period: Time::Span)?
      JoobQ.config.queues[queue]?.try(&.throttle_limit) ||
        @queue_throttles.get(queue).try { |t| {limit: t.limit, period: t.period_ms.milliseconds} }
    end

    # Opens one throttle slot for the queue, atomically (SET NX PX): true when the rate window allows another claim.
    private def throttle_slot_open?(queue : String, throttle : NamedTuple(limit: Int32, period: Time::Span)) : Bool
      min_interval = (throttle[:period].total_milliseconds / throttle[:limit]).to_i64
      min_interval = 1_i64 if min_interval < 1
      !@redis.set(THROTTLE_PREFIX + queue, "1", px: min_interval, nx: true).nil?
    end

    # Atomically claims the head of `queue` into its processing list and records the lease (CLAIM), then builds the
    # view (an engine step is started first). Returns nil when the queue is empty.
    private def claim_one(worker_id : String, queue : String, lease_ttl_ms : Int64) : Views::SdkLeasedTask | Bool | Nil
      now = Time.utc.to_unix_ms
      until_ms = now + lease_ttl_ms
      token = Random::Secure.urlsafe_base64(24)
      # The script always returns an array (never a Redis nil reply, which JoobQ::RedisPool#eval cannot cast): `[]`
      # for an empty queue, `[raw]` for a malformed task (left in processing), `[raw, lease_json]` for a claim.
      result = @redis.eval(CLAIM,
        [JoobQ::Keys.queue(queue), PROCESSING_PREFIX + queue, LEASE_PREFIX + token, LEASES, ACTIVE_PREFIX + queue],
        [token, worker_id, now.to_s, until_ms.to_s, (lease_ttl_ms + LEASE_GRACE_MS).to_s, queue])
      return nil unless result.is_a?(Array)
      return nil if result.empty? # empty queue
      lease_json = result[1]?.try(&.to_s)
      if lease_json.nil? || lease_json.empty?
        Log.warn { "Skipped a malformed task on queue #{queue}; it was left in processing for inspection" }
        return nil
      end
      build_leased_task(StoredLease.from_json(lease_json), result[0].to_s, now)
    rescue ex : JSON::ParseException
      Log.warn(exception: ex) { "Could not read a claimed lease on queue #{queue}" }
      nil
    end

    # False for an engine step the run no longer expects (a duplicate, a stale attempt, a run winding down): its lease is
    # dropped and the step is not handed out.
    private def build_leased_task(lease : StoredLease, raw : String, now : Int64) : Views::SdkLeasedTask | Bool | Nil
      doc = JSON.parse(raw).as_h? || return
      if engine_step?(lease)
        job = begin
          engine_job(lease)
        rescue JSON::ParseException | ArgumentError # not what the engine writes: drop it, never hold its lease for good
          Log.warn { "Dropped an unreadable entry on #{lease.queue}" }
          release_lease(lease)
          return false
        end
        unless JoobQPro::Workflows::RemoteActivities.begin(job, store: @workflows)
          release_lease(lease)
          return false
        end
        begin
          return engine_step_task(lease, job)
        rescue ex # the step is started: fail this attempt (the engine retries it by its policy) and free the lease
          Log.warn(exception: ex) { "Could not hand out step #{job.step_id} of #{job.workflow_id}" }
          JoobQPro::Workflows::RemoteActivities.fail(job, "GatewayError", "The gateway could not hand the step out", store: @workflows) rescue nil
          release_lease(lease)
          return false
        end
      end
      # A job past its `expires` is not run: it goes to the dead letter queue (as JoobQ's Timeout middleware does for a
      # Crystal worker), and the poll looks at the next one.
      if (expires = doc["expires"]?.try(&.as_i64?)) && expires < now
        dead_letter_expired(lease, doc, now)
        return false
      end
      # `until_executing`: the uniqueness lock is released the moment the job is claimed, so an identical job can be
      # enqueued again while this one runs. Only the holding jid frees it (release_unique is owner-checked).
      if doc["unique_mode"]?.try(&.as_s?) == "until_executing"
        if (lk = doc["unique_lock"]?.try(&.as_s?)) && (owner = doc["jid"]?.try(&.as_s?))
          SdkJobWriter.release_unique(@redis, lk, owner)
        end
      end

      payload = if p = doc["payload"]?
                  unseal_payload(p, doc["encrypt_fields"]?.try(&.as_a?), lease.name)
                else
                  JSON::Any.new(doc.reject("jid", "queue", "type", "context", "status", "retries", "max_retries", "enqueued_at", "expires", "v"))
                end
      context = doc["context"]?.try(&.as_h?) || {} of String => JSON::Any
      Views::SdkLeasedTask.new(lease.lease_token, lease.kind, lease.id, lease.queue, lease.name, lease.attempt, lease.max_retries,
        payload, context, nil, nil, {} of String => JSON::Any, lease.lease_until_ms)
    rescue JSON::ParseException
      nil
    end

    # The view of an engine step the gateway just started: the run's input as payload, the completed steps' outputs as
    # checkpoints, the context the run was started with.
    private def engine_step_task(lease : StoredLease, job : JoobQPro::Workflows::ActivityJob) : Views::SdkLeasedTask
      wf_id = job.workflow_id
      checkpoints = {} of String => JSON::Any
      loaded = @workflows.load(wf_id)
      loaded.try &.[0].steps.each { |sid, step| checkpoints[sid] = step.output if step.status.completed? }
      Views::SdkLeasedTask.new(lease.lease_token, lease.kind, lease.id, lease.queue, lease.name, job.attempt, lease.max_retries,
        JSON.parse(job.input_json), run_context(wf_id, loaded.try(&.[0])), wf_id, job.step_id, checkpoints, lease.lease_until_ms,
        job.heartbeat_ms)
    end

    private def unseal_payload(payload : JSON::Any, encrypt_fields : Array(JSON::Any)?, job_type : String) : JSON::Any
      return payload unless encrypt_fields && !encrypt_fields.empty?
      hash = payload.as_h?.try(&.dup) || return payload
      keys = PayloadKeys.from_env || JoobQ.config.payload_keys || JoobQ::Encryption::Keys.from_env
      return payload unless keys

      encrypt_fields.each do |field_any|
        field = field_any.as_s? || next
        if cipher = hash[field]?.try(&.as_s?)
          begin
            opened = JoobQ::Encryption.open(cipher, job_type, field, keys)
            hash[field] = JSON.parse(opened)
          rescue JSON::ParseException
            hash[field] = JSON::Any.new(opened || cipher)
          rescue JoobQ::Encryption::Error
          end
        end
      end
      JSON::Any.new(hash)
    end

    # A lease the sweeper has taken back (its deadline passed) is gone, even while its record is still readable.
    private def load_lease(token : String, worker_id : String) : StoredLease
      gone = NotFound.new("Task lease #{token.inspect} has expired or does not exist")
      raw = @redis.get(LEASE_PREFIX + token) || raise gone
      raise gone unless @redis.zscore(LEASES, token)
      lease = StoredLease.from_json(raw)
      if lease.worker_id != worker_id
        raise Forbidden.new("Task lease belongs to another worker", "lease_owner_mismatch")
      end
      lease
    end

    # Takes the lease out of the open set before its outcome is applied: of a late `complete` and the sweeper, only one
    # wins, so a task is never both finished and queued again.
    private def claim_lease!(lease : StoredLease) : Nil
      return if @redis.zrem(LEASES, lease.lease_token) == 1
      raise NotFound.new("Task lease #{lease.lease_token.inspect} has expired or does not exist")
    end

    private def dead_letter_expired(lease : StoredLease, doc : Hash(String, JSON::Any), now : Int64) : Nil
      doc["status"] = JSON::Any.new("dead")
      doc["error"] = JSON::Any.new({
        "type"         => JSON::Any.new(JOB_EXPIRED),
        "message"      => JSON::Any.new("The job expired before a worker took it (expires #{doc["expires"]})"),
        "retryable"    => JSON::Any.new(false),
        "sdk_language" => JSON::Any.new("gateway"),
      })
      # counted in its Pro batch, then dead letter, then free the lease: a failure in between leaves a duplicate (counted
      # once), never a lost job
      count_in_batch(doc, SdkBatches::DEAD)
      JoobQ::DeadLetterQueue.add(@redis, now, [JSON::Any.new(doc).to_json])
      release_lease(lease)
      # the job never ran: its uniqueness lock (either release mode) is freed, owner-checked
      if (lk = doc["unique_lock"]?.try(&.as_s?)) && (owner = doc["jid"]?.try(&.as_s?))
        SdkJobWriter.release_unique(@redis, lk, owner)
      end
      JoobQ::Events.emit("job.dead") { {jid: lease.id, queue: lease.queue, type: lease.name, error: "expired", worker_id: lease.worker_id} }
      Log.info { "Dead-lettered expired job #{lease.id} of queue #{lease.queue}" }
    end

    private def release_lease(lease : StoredLease) : Nil
      @redis.pipelined do |pipe|
        pipe.del(LEASE_PREFIX + lease.lease_token)
        pipe.zrem(LEASES, lease.lease_token)
        pipe.lrem(PROCESSING_PREFIX + lease.queue, 1, lease.raw_job)
      end
      remaining = @redis.decr(ACTIVE_PREFIX + lease.queue)
      @redis.del(ACTIVE_PREFIX + lease.queue) if remaining < 0
    end

    private def touch_worker(worker_id : String, delta_leases : Int32 = 0) : Nil
      key = JoobQ::WorkerRegistry::PREFIX + worker_id
      raw = @redis.get(key) || return
      info = JoobQ::WorkerInfo.from_json(raw)
      now = Time.utc.to_unix_ms
      active = Math.max(0, (info.active_leases || info.fibers_active) + delta_leases)
      updated = JoobQ::WorkerInfo.new(
        id: info.id,
        host: info.host,
        pid: info.pid,
        version: info.version,
        started_at: info.started_at,
        status: info.status,
        queues: info.queues,
        concurrency: info.concurrency,
        fibers_active: active,
        rss_kb: info.rss_kb,
        cpu_pct: info.cpu_pct,
        last_heartbeat: now,
        sdk_language: info.sdk_language,
        sdk_version: info.sdk_version,
        service_name: info.service_name,
        team: info.team,
        active_leases: active,
        poll_latency_ms: info.poll_latency_ms,
        delivery_mode: info.delivery_mode
      )
      ttl_sec = JoobQ::WorkerRegistry::TTL.total_seconds.to_i
      @redis.pipelined do |pipe|
        pipe.set(key, updated.to_json, ex: ttl_sec)
        pipe.zadd(JoobQ::WorkerRegistry::INDEX, now, worker_id)
      end
    rescue
    end
  end
end
