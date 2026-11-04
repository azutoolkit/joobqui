module JoobQUI::Api::Resources
  # Embedded Polyglot SDK Gateway (`/api/v1/sdk/*`).
  # Exposes ONLY Producer + Worker Execution operations (zero management routes: pause, resume, redrive,
  # cancel, terminate, and concurrency resizing happen exclusively in `/ui/` and are enforced here).
  class SdkGateway
    LEASE_PREFIX   = "joobqui:sdk:lease:"
    ACTIVE_PREFIX  = "joobqui:sdk:active:"
    PUSH_CB_PREFIX = "joobqui:sdk:callbacks"

    SUPPORTED_LANGUAGES = %w[go ruby python java rust typescript php dotnet crystal]

    # The stand-in step of a code-first SDK workflow, whose own steps run inside the SDK worker (reported as
    # checkpoints), and the signal it waits on. Nothing may send that signal (it would close the run while the SDK
    # worker still runs it) and no checkpoint or lease may use that step id (it would schedule it as an activity).
    POLYGLOT_STEP   = "execute"
    POLYGLOT_SIGNAL = "joobqui.sdk.execute"

    def self.refuse_reserved_signal!(name : String) : Nil
      raise Invalid.new("Signal #{POLYGLOT_SIGNAL.inspect} is reserved for SDK workflows") if name == POLYGLOT_SIGNAL
    end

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
      lease_until_ms : Int64 do
      include JSON::Serializable
    end

    def initialize(@store : JoobQ::RedisStore, @workflows : JoobQPro::Workflows::Store,
                   @client : JoobQPro::Workflows::Client, @version : String = "0.1.0")
      @redis = @store.redis
    end

    DESCRIPTION = "Producer and Worker Execution API for polyglot JoobQ & JoobQ Pro SDKs. Management operations (pause, resume, redrive, cancel, terminate) are intentionally excluded and performed exclusively in the JoobQUI operator console."

    # Builds a standalone Azu::App with only the 10 SDK endpoints so `GET /api/v1/sdk/openapi.json`
    # and `./bin/joobqui-selfhosted sdk:openapi` emit a clean, dedicated OpenAPI 3.1 specification.
    def openapi_document : Azu::OpenAPI::Document
      cfg = AzuAuth.configure(Azu::Configuration.new)
      cfg.router.head_wrapping = false
      sdk_app = Azu::App.new(cfg)
      routes(cfg.router)
      Azu::OpenAPI.document(sdk_app, Azu::OpenAPI::Info.new("JoobQ Polyglot SDK Gateway API", @version, DESCRIPTION), [Azu::OpenAPI::Server.new(Handler::PREFIX)])
    end

    def routes(router : Azu::Router) : Nil
      router.endpoint(Endpoints::Sdk::OpenApiEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::EnqueueJobEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::StartWorkflowEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::SignalWorkflowEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::RegisterWorkerEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::DeregisterWorkerEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::PollTasksEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::HeartbeatTaskEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::CompleteTaskEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Sdk::FailTaskEndpoint.new(self), prefix: Handler::PREFIX)
    end

    def enqueue_job(req : Endpoints::Sdk::EnqueueJobRequest, api_req : Request) : Views::SdkJobEnqueued
      jid = req.jid.try(&.strip.presence) || UUID.random.to_s
      api_req.audit("sdk.job.enqueue", "queue #{Api.clean(req.queue, 80)}", "jid #{Api.clean(jid, 64)}")

      if unique_key = req.unique_key.try(&.strip.presence)
        ttl_ms = (req.unique_ttl_ms || 3_600_000_i64).clamp(1_000_i64, 604_800_000_i64)
        lock_key = "joobq:unique:#{req.queue}:#{Digest::SHA256.hexdigest(unique_key)}"
        existing = @redis.get(lock_key)
        return Views::SdkJobEnqueued.new(existing, req.queue, "deduplicated") if existing
        @redis.set(lock_key, jid, px: ttl_ms)
      end

      payload_hash = req.payload.as_h?.try(&.dup) || {"value" => req.payload}
      unless req.encrypt_fields.empty?
        keys = PayloadKeys.from_env || JoobQ.config.payload_keys || JoobQ::Encryption::Keys.from_env
        raise Invalid.new("encrypt_fields requested, but JOOBQUI_PAYLOAD_KEYS is not configured") unless keys
        req.encrypt_fields.each do |field|
          if val = payload_hash[field]?
            plaintext = val.as_s? || val.to_json
            payload_hash[field] = JSON::Any.new(JoobQ::Encryption.seal(plaintext, req.job_type, field, keys))
          end
        end
      end

      now = Time.utc.to_unix_ms
      job_doc = {
        "jid"            => JSON::Any.new(jid),
        "queue"          => JSON::Any.new(req.queue),
        "type"           => JSON::Any.new(req.job_type),
        "payload"        => JSON::Any.new(payload_hash),
        "context"        => JSON::Any.new(req.context),
        "encrypt_fields" => JSON::Any.new(req.encrypt_fields.map { |f| JSON::Any.new(f) }),
        "status"         => JSON::Any.new(req.delay_ms > 0 ? "scheduled" : "enqueued"),
        "retries"        => JSON::Any.new(req.max_retries.to_i64),
        "max_retries"    => JSON::Any.new(req.max_retries.to_i64),
        "enqueued_at"    => JSON::Any.new(now),
        "expires"        => JSON::Any.new(JoobQ.config.expires.from_now.to_unix_ms),
      }
      raw = JSON::Any.new(job_doc).to_json

      if req.delay_ms > 0
        @redis.zadd(JoobQ::RedisStore::DELAYED_SET, now + req.delay_ms, raw)
        Views::SdkJobEnqueued.new(jid, req.queue, "scheduled")
      else
        @redis.rpush(req.queue, raw)
        dispatch_push_callbacks(req.queue)
        Views::SdkJobEnqueued.new(jid, req.queue, "enqueued")
      end
    end

    def start_workflow(req : Endpoints::Sdk::StartWorkflowRequest, api_req : Request) : Views::SdkWorkflowStarted
      wf_id = req.id.try(&.strip.presence) || UUID.random.to_s
      raise Invalid.new("Invalid workflow id") unless JoobQPro::Workflows::Definition.valid_id?(wf_id)
      api_req.audit("sdk.workflow.start", "workflow #{Api.clean(req.name, 80)}", "id #{Api.clean(wf_id, 64)}")

      definition = polyglot_definition(req.name, @workflows.latest_definition(req.name))

      id, created = @client.try_start(req.name, req.input, id: wf_id, search_attributes: req.search_attributes, build: req.build)
      if created && polyglot?(definition)
        # Polyglot code-first workflow: enqueue workflow orchestration task onto `req.task_queue`
        task_doc = {
          "jid"         => JSON::Any.new(id),
          "kind"        => JSON::Any.new("workflow"),
          "queue"       => JSON::Any.new(req.task_queue),
          "type"        => JSON::Any.new(req.name),
          "workflow_id" => JSON::Any.new(id),
          "payload"     => req.input,
          "context"     => JSON::Any.new(req.context),
          "status"      => JSON::Any.new("enqueued"),
          "retries"     => JSON::Any.new(3_i64),
          "max_retries" => JSON::Any.new(3_i64),
          "enqueued_at" => JSON::Any.new(Time.utc.to_unix_ms),
          "expires"     => JSON::Any.new(JoobQ.config.expires.from_now.to_unix_ms),
        }
        @redis.rpush(req.task_queue, JSON::Any.new(task_doc).to_json)
        dispatch_push_callbacks(req.task_queue)
      end

      Views::SdkWorkflowStarted.new(id, created, "running")
    rescue ex : ArgumentError | KeyError
      raise Invalid.new(ex.message.to_s)
    end

    def signal_workflow(id : String, req : Endpoints::Sdk::SignalWorkflowRequest, api_req : Request) : Views::SdkWorkflowSignaled
      api_req.audit("sdk.workflow.signal", "workflow #{Api.clean(id, 80)}", "signal #{Api.clean(req.name, 64)}")
      SdkGateway.refuse_reserved_signal!(req.name)
      accepted = @client.signal(id, req.name, req.payload)
      Views::SdkWorkflowSignaled.new(id, accepted)
    rescue JoobQPro::Workflows::WorkflowNotFound
      raise NotFound.new("Workflow #{id.inspect} was not found")
    end

    def register_worker(req : Endpoints::Sdk::RegisterWorkerRequest) : Views::SdkWorkerRegistered
      lang = req.sdk_language.strip.downcase
      raise Invalid.new("task_queues must not be empty") if req.task_queues.empty?
      unless %w[poll push].includes?(req.delivery_mode)
        raise Invalid.new("delivery_mode must be 'poll' or 'push'")
      end
      if req.delivery_mode == "push" && req.callback_url.try(&.strip.presence).nil?
        raise Invalid.new("callback_url is required when delivery_mode is 'push'")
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
        if req.delivery_mode == "push" && (cb = req.callback_url)
          pipe.hset(PUSH_CB_PREFIX, req.worker_id, {url: cb, queues: req.task_queues}.to_json)
        end
      end
      Views::SdkWorkerRegistered.new(req.worker_id, "running", JoobQ::WorkerRegistry::TTL.total_milliseconds.to_i64)
    end

    def deregister_worker(worker_id : String) : Views::SdkWorkerRegistered
      @redis.pipelined do |pipe|
        pipe.del(JoobQ::WorkerRegistry::PREFIX + worker_id)
        pipe.zrem(JoobQ::WorkerRegistry::INDEX, worker_id)
        pipe.hdel(PUSH_CB_PREFIX, worker_id)
      end
      Views::SdkWorkerRegistered.new(worker_id, "stopped", 0_i64)
    end

    def poll_tasks(req : Endpoints::Sdk::PollTasksRequest) : Views::SdkPollResponse
      raise Invalid.new("task_queues must not be empty") if req.task_queues.empty?

      touch_worker(req.worker_id)
      tasks = claim_tasks(req.worker_id, req.task_queues, req.max_tasks, req.lease_ttl_ms)
      if tasks.empty? && req.timeout_ms > 0
        deadline = Time.instant + req.timeout_ms.milliseconds
        while tasks.empty? && Time.instant < deadline
          sleep 50.milliseconds
          tasks = claim_tasks(req.worker_id, req.task_queues, req.max_tasks, req.lease_ttl_ms)
        end
      end
      touch_worker(req.worker_id, tasks.size) unless tasks.empty?
      Views::SdkPollResponse.new(tasks)
    end

    def heartbeat_task(token : String, req : Endpoints::Sdk::HeartbeatTaskRequest) : Views::SdkHeartbeatResponse
      lease = load_lease(token, req.worker_id)
      touch_worker(req.worker_id)
      now = Time.utc.to_unix_ms
      until_ms = now + req.lease_ttl_ms
      updated = StoredLease.new(
        lease.lease_token, lease.worker_id, lease.kind, lease.id, lease.queue, lease.name,
        lease.attempt, lease.max_retries, lease.raw_job, lease.workflow_id, lease.step_id,
        lease.started_at, until_ms
      )
      @redis.set(LEASE_PREFIX + token, updated.to_json, px: req.lease_ttl_ms)

      cancel_requested = false
      if wf_id = lease.workflow_id
        if state_seq = @workflows.load(wf_id)
          state = state_seq[0]
          cancel_requested = state.cancel_requested || state.closed?
          if step_id = lease.step_id
            @workflows.append_blind(wf_id, [JoobQPro::Workflows::HistoryEvent.build(
              JoobQPro::Workflows::EventType::StepHeartbeat,
              step_id: step_id,
              attempt: lease.attempt
            )], wake: false)
          end
        end
      end

      Views::SdkHeartbeatResponse.new(cancel_requested, until_ms)
    end

    def complete_task(token : String, req : Endpoints::Sdk::CompleteTaskRequest) : Views::SdkTaskOutcome
      lease = load_lease(token, req.worker_id)
      now = Time.utc.to_unix_ms

      if wf_id = lease.workflow_id
        record_checkpoints(wf_id, req.checkpoints, now)
        if lease.kind == "workflow"
          @workflows.modify(wf_id) do |state, _|
            next if state.closed?
            JoobQPro::Workflows::Store::Change.new([
              JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::WorkflowCompleted, ts: now, output: req.output),
            ])
          end
        elsif step_id = lease.step_id
          @workflows.modify(wf_id) do |state, _|
            next if state.closed?
            JoobQPro::Workflows::Store::Change.new([
              JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepCompleted, step_id: step_id, attempt: lease.attempt, ts: now, output: req.output),
            ])
          end
        end
      end

      duration_sec = Math.max(0.001, (now - lease.started_at) / 1000.0)
      @redis.pipelined do |pipe|
        pipe.hincrby("joobq:stats:processed", lease.queue, 1)
        pipe.hincrby(JoobQ::Latency::KEY, "#{lease.queue}|#{JoobQ::Latency.bucket(duration_sec)}", 1)
      end
      release_lease(lease)
      touch_worker(lease.worker_id, -1)
      JoobQ::Events.emit("job.completed") { {jid: lease.id, queue: lease.queue, type: lease.name, duration_ms: now - lease.started_at, worker_id: lease.worker_id} }
      Views::SdkTaskOutcome.new(token, "completed")
    end

    def fail_task(token : String, req : Endpoints::Sdk::FailTaskRequest) : Views::SdkTaskOutcome
      lease = load_lease(token, req.worker_id)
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

      outcome_status = "failed"
      if wf_id = lease.workflow_id
        record_checkpoints(wf_id, req.checkpoints, now)
        if lease.kind == "workflow"
          @workflows.modify(wf_id) do |state, _|
            next if state.closed?
            JoobQPro::Workflows::Store::Change.new([
              JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::WorkflowFailed, ts: now, error: error_any),
            ])
          end
        elsif step_id = lease.step_id
          @workflows.modify(wf_id) do |state, _|
            next if state.closed?
            JoobQPro::Workflows::Store::Change.new([
              JoobQPro::Workflows::HistoryEvent.new(JoobQPro::Workflows::EventType::StepFailed, error_any, step_id: step_id, attempt: lease.attempt, ts: now),
            ])
          end
        end
      else
        # Standard queue job retry / DeadLetterQueue transitions
        parsed = JSON.parse(lease.raw_job).as_h? || {} of String => JSON::Any
        remaining = (parsed["retries"]?.try(&.as_i?) || 0) - 1
        if req.retryable && remaining >= 0
          parsed["retries"] = JSON::Any.new(remaining.to_i64)
          parsed["status"] = JSON::Any.new("retrying")
          parsed["error"] = error_any
          @redis.rpush(lease.queue, JSON::Any.new(parsed).to_json)
          outcome_status = "retrying"
        else
          parsed["retries"] = JSON::Any.new(0_i64)
          parsed["status"] = JSON::Any.new("dead")
          parsed["error"] = error_any
          JoobQ::DeadLetterQueue.add(@redis, now, [JSON::Any.new(parsed).to_json])
          outcome_status = "dead"
        end
      end

      release_lease(lease)
      touch_worker(lease.worker_id, -1)
      JoobQ::Events.emit(outcome_status == "dead" ? "job.dead" : "job.failed") { {jid: lease.id, queue: lease.queue, type: lease.name, error: req.error_message, worker_id: lease.worker_id} }
      Views::SdkTaskOutcome.new(token, outcome_status)
    end

    # The engine only waits on the stand-in step (a signal no one sends): the SDK task closes the run with
    # `WorkflowCompleted`/`WorkflowFailed`. An activity step would make a Crystal worker on `wf_activities` run it
    # and fail with "no activity registered as <workflow name>".
    private def polyglot_definition(name : String, latest : JoobQPro::Workflows::Definition?) : JoobQPro::Workflows::Definition
      return latest if latest && !legacy_polyglot?(latest)
      @client.register(JoobQPro::Workflows::Definition.new(
        name: name,
        steps: [JoobQPro::Workflows::Step.signal(POLYGLOT_STEP, POLYGLOT_SIGNAL)],
        version: latest.try { |old| old.version + 1 } || 1,
      ))
    end

    private def polyglot?(definition : JoobQPro::Workflows::Definition) : Bool
      step = definition.steps.first?
      definition.steps.size == 1 && !step.nil? && step.id == POLYGLOT_STEP && step.signal == POLYGLOT_SIGNAL
    end

    # Stand-ins registered by earlier versions: one activity step named after the workflow.
    private def legacy_polyglot?(definition : JoobQPro::Workflows::Definition) : Bool
      step = definition.steps.first?
      definition.steps.size == 1 && !step.nil? && step.id == POLYGLOT_STEP &&
        step.kind.activity? && step.activity == definition.name
    end

    private def claim_tasks(worker_id : String, queues : Array(String), max_tasks : Int32, lease_ttl_ms : Int64) : Array(Views::SdkLeasedTask)
      claimed = [] of Views::SdkLeasedTask
      queues.each do |queue|
        break if claimed.size >= max_tasks
        # Operator controls in `/ui/` are strictly enforced here: paused queues and concurrency limits
        next if @store.paused?(queue)
        if desired = @store.desired_concurrency(queue)
          active = (@redis.get(ACTIVE_PREFIX + queue).try(&.to_i?) || 0)
          next if active >= desired[:count]
        end

        while claimed.size < max_tasks
          raw = @redis.lpop(queue)
          break unless raw

          task = build_leased_task(worker_id, queue, raw, lease_ttl_ms)
          claimed << task if task
        end
      end
      claimed
    end

    private def build_leased_task(worker_id : String, queue : String, raw : String, lease_ttl_ms : Int64) : Views::SdkLeasedTask?
      doc = JSON.parse(raw).as_h? || return
      now = Time.utc.to_unix_ms
      until_ms = now + lease_ttl_ms
      token = Random::Secure.urlsafe_base64(24)

      wf_id = doc["workflow_id"]?.try(&.as_s?)
      step_id = doc["step_id"]?.try(&.as_s?).try { |sid| sid unless sid == POLYGLOT_STEP }
      kind = doc["kind"]?.try(&.as_s?) || (wf_id && step_id ? "activity" : "job")
      id = doc["jid"]?.try(&.as_s?) || wf_id || UUID.random.to_s
      name = doc["activity"]?.try(&.as_s?) || doc["type"]?.try(&.as_s?) || doc["job_type"]?.try(&.as_s?) || queue
      max_retries = doc["max_retries"]?.try(&.as_i?) || 3
      retries_left = doc["retries"]?.try(&.as_i?) || max_retries
      attempt = doc["attempt"]?.try(&.as_i?) || (max_retries - retries_left + 1).clamp(1, 1000)

      payload = if input_json = doc["input_json"]?.try(&.as_s?)
                  JSON.parse(input_json)
                elsif p = doc["payload"]?
                  unseal_payload(p, doc["encrypt_fields"]?.try(&.as_a?), name)
                else
                  JSON::Any.new(doc.reject("jid", "queue", "type", "context", "status", "retries", "max_retries", "enqueued_at", "expires"))
                end

      context_map = doc["context"]?.try(&.as_h?) || {} of String => JSON::Any

      checkpoints = {} of String => JSON::Any
      if wf_id
        if loaded = @workflows.load(wf_id)
          state = loaded[0]
          state.steps.each do |sid, sstate|
            checkpoints[sid] = sstate.output if sstate.status.completed?
          end
          if step_id
            @workflows.modify(wf_id) do |st, _|
              next if st.closed?
              events = [] of JoobQPro::Workflows::HistoryEvent
              if st.step(step_id).status.pending?
                events << JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepScheduled, step_id: step_id, attempt: attempt, ts: now, kind: "activity", activity: name, input: payload)
              end
              events << JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepStarted, step_id: step_id, attempt: attempt, ts: now)
              JoobQPro::Workflows::Store::Change.new(events, wake: false)
            end
          end
        end
      end

      stored = StoredLease.new(token, worker_id, kind, id, queue, name, attempt, max_retries, raw, wf_id, step_id, now, until_ms)
      @redis.pipelined do |pipe|
        pipe.set(LEASE_PREFIX + token, stored.to_json, px: lease_ttl_ms)
        pipe.incr(ACTIVE_PREFIX + queue)
        pipe.expire(ACTIVE_PREFIX + queue, 300)
        pipe.lpush("joobq:processing:#{queue}", raw)
      end

      Views::SdkLeasedTask.new(token, kind, id, queue, name, attempt, max_retries, payload, context_map, wf_id, step_id, checkpoints, until_ms)
    rescue JSON::ParseException
      nil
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

    private def record_checkpoints(wf_id : String, checkpoints : Hash(String, JSON::Any)?, now : Int64) : Nil
      return unless checkpoints && !checkpoints.empty?

      @workflows.modify(wf_id) do |state, _|
        next if state.closed?
        events = [] of JoobQPro::Workflows::HistoryEvent
        checkpoints.each do |step_id, output|
          next if step_id == POLYGLOT_STEP || state.step(step_id).status.completed?
          events << JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepScheduled, step_id: step_id, attempt: 1, ts: now, kind: "activity", activity: step_id, input: JSON::Any.new(nil))
          events << JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepStarted, step_id: step_id, attempt: 1, ts: now)
          events << JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::StepCompleted, step_id: step_id, attempt: 1, ts: now, output: output)
        end
        events.empty? ? nil : JoobQPro::Workflows::Store::Change.new(events, wake: false)
      end
    end

    private def load_lease(token : String, worker_id : String) : StoredLease
      raw = @redis.get(LEASE_PREFIX + token) || raise NotFound.new("Task lease #{token.inspect} has expired or does not exist")
      lease = StoredLease.from_json(raw)
      if lease.worker_id != worker_id
        raise Forbidden.new("Task lease belongs to another worker", "lease_owner_mismatch")
      end
      lease
    end

    private def release_lease(lease : StoredLease) : Nil
      @redis.pipelined do |pipe|
        pipe.del(LEASE_PREFIX + lease.lease_token)
        pipe.lrem("joobq:processing:#{lease.queue}", 1, lease.raw_job)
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

    def self.sign_push_payload(body : String, timestamp_ms : Int64, token : String) : String
      mac = OpenSSL::HMAC.hexdigest(:sha256, token, "#{timestamp_ms}.#{body}")
      "t=#{timestamp_ms},v1=#{mac}"
    end

    def self.verify_push_signature(body : String, signature_header : String, token : String,
                                   now_ms : Int64 = Time.utc.to_unix_ms, tolerance_ms : Int64 = 300_000_i64) : Bool
      ts_str = nil
      v1_str = nil
      signature_header.split(',').each do |part|
        k, _, v = part.strip.partition('=')
        ts_str = v if k == "t"
        v1_str = v if k == "v1"
      end
      ts = ts_str.try(&.to_i64?) || return false
      sig = v1_str.try(&.presence) || return false
      return false if (now_ms - ts).abs > tolerance_ms

      expected = OpenSSL::HMAC.hexdigest(:sha256, token, "#{ts}.#{body}")
      return false unless sig.bytesize == expected.bytesize
      Crypto::Subtle.constant_time_compare(sig.to_slice, expected.to_slice)
    end

    private def dispatch_push_callbacks(queue : String) : Nil
      callbacks = @redis.hgetall(PUSH_CB_PREFIX)
      return if callbacks.empty?

      sdk_token = ENV["JOOBQUI_SDK_TOKEN"]?.try(&.strip.presence)
      callbacks.each do |worker_id, raw|
        info = JSON.parse(raw)
        queues = info["queues"]?.try(&.as_a?).try(&.compact_map(&.as_s?)) || [] of String
        url = info["url"]?.try(&.as_s?)
        next unless url && queues.includes?(queue)

        spawn(name: "sdk-push-#{worker_id}") do
          claimed = claim_tasks(worker_id, [queue], 1, 30_000_i64)
          if task = claimed.first?
            begin
              body = task.to_json
              uri = URI.parse(url)
              client = HTTP::Client.new(uri)
              client.connect_timeout = 2.seconds
              client.read_timeout = 10.seconds
              headers = HTTP::Headers{"Content-Type" => "application/json", "X-JoobQ-Worker-Id" => worker_id}
              if sdk_token
                headers["X-JoobQ-Signature"] = SdkGateway.sign_push_payload(body, Time.utc.to_unix_ms, sdk_token)
              end
              res = client.post(uri.request_target, headers: headers, body: body)
              client.close
              unless (200..299).includes?(res.status_code)
                # Return task to queue if push webhook refused it
                @redis.lpush(queue, load_lease(task.lease_token, worker_id).raw_job)
                release_lease(load_lease(task.lease_token, worker_id))
              end
            rescue
            end
          end
        end
      rescue
      end
    end
  end
end
