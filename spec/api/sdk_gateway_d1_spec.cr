require "./workflow_support"

# Workstream D1: the SDK gateway's claim/retry/throttle correctness fixes, per-job expiry/timeout, the
# `POST /sdk/schedules` route, and a scheduled SDK workflow reaching an SDK worker.
private alias Sdk = JoobQUI::Api::Endpoints::Sdk
private alias Gateway = JoobQUI::Api::Resources::SdkGateway

private def new_gateway : Gateway
  workflows = JoobQPro::Workflows::Store.new(ApiSpec.store.redis)
  Gateway.new(ApiSpec.store, workflows, JoobQPro::Workflows::Client.new(workflows))
end

private def enqueue_http(**fields) : JSON::Any
  reply = ApiSpec.post("/api/v1/sdk/jobs", fields, headers: ApiSpec::HEADER, on: AccessSpec.api)
  reply.status.should eq(201)
  reply.json
end

describe "SDK gateway D1 correctness" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "claims a task atomically into processing with its lease, so a crash between claim and process loses nothing" do
    redis = ApiSpec.store.redis
    enqueue_http(queue: "atomic-q", job_type: "T", payload: {a: 1}, max_retries: 2)

    gateway = new_gateway
    poll = gateway.poll_tasks(Sdk::PollTasksRequest.new(worker_id: "w1", task_queues: ["atomic-q"], max_tasks: 1))
    poll.tasks.size.should eq(1)

    # The job is simultaneously out of the queue, in the processing list, and leased — never in a gap where a crash
    # could drop it (the old LPOP-then-LPUSH left exactly such a gap).
    ApiSpec.store.queue_size("atomic-q").should eq(0)
    redis.llen("joobq:processing:atomic-q").should eq(1)
    redis.zcard(Gateway::LEASES).should eq(1)

    # The worker "crashes" (never acks). The expired lease is returned to the queue: the job is recovered, not lost.
    gateway.reap_expired_leases(Time.utc.to_unix_ms + 120_000).should eq(1)
    ApiSpec.store.queue_size("atomic-q").should eq(1)
    redis.llen("joobq:processing:atomic-q").should eq(0)
  end

  it "re-enqueues a failed job through the delayed set with exponential backoff, not straight back onto the queue" do
    redis = ApiSpec.store.redis
    enqueue_http(queue: "backoff-q", job_type: "T", payload: {a: 1}, max_retries: 2)
    gateway = new_gateway
    token = gateway.poll_tasks(Sdk::PollTasksRequest.new(worker_id: "w1", task_queues: ["backoff-q"], max_tasks: 1)).tasks.first.lease_token

    now = Time.utc.to_unix_ms
    gateway.fail_task(token, Sdk::FailTaskRequest.new(worker_id: "w1", error_class: "E", error_message: "boom", retryable: true))

    # Not back on the queue; waiting in the delayed set instead.
    ApiSpec.store.queue_size("backoff-q").should eq(0)
    redis.zcard(JoobQ::RedisStore::DELAYED_SET).should eq(1)

    # Attempt 1 backs off ~2s (2^1 * 1000): not due at +1s, due by +2.5s.
    gateway.sweep(0_i64, now + 1_000)
    ApiSpec.store.queue_size("backoff-q").should eq(0)
    gateway.sweep(0_i64, now + 2_500)
    ApiSpec.store.queue_size("backoff-q").should eq(1)
  end

  it "applies the queue throttle when claiming: at most one task per rate window" do
    JoobQ.config.queues["throttle-q"] = JoobQ::Queue(ApiSpecJob).new("throttle-q", 1, {limit: 1, period: 10.seconds})
    begin
      3.times { enqueue_http(queue: "throttle-q", job_type: "T", payload: {a: 1}) }
      gateway = new_gateway

      first = gateway.poll_tasks(Sdk::PollTasksRequest.new(worker_id: "w1", task_queues: ["throttle-q"], max_tasks: 5))
      first.tasks.size.should eq(1) # the rate window allows one, even though five were asked for and three are queued

      again = gateway.poll_tasks(Sdk::PollTasksRequest.new(worker_id: "w1", task_queues: ["throttle-q"], max_tasks: 5))
      again.tasks.size.should eq(0) # window still closed

      ApiSpec.store.redis.del(Gateway::THROTTLE_PREFIX + "throttle-q") # window reopens
      gateway.poll_tasks(Sdk::PollTasksRequest.new(worker_id: "w1", task_queues: ["throttle-q"], max_tasks: 5)).tasks.size.should eq(1)
    ensure
      JoobQ.config.queues.delete("throttle-q")
    end
  end

  it "stores per-job expires_ms and timeout_ms on the job document" do
    now = Time.utc.to_unix_ms
    enqueue_http(queue: "exp-q", job_type: "T", payload: {a: 1}, expires_ms: 5_000, timeout_ms: 1_234)

    raw = ApiSpec.store.redis.lindex("exp-q", 0).not_nil!
    doc = JSON.parse(raw)
    doc["expires"].as_i64.should be_close(now + 5_000, 2_000)
    doc["timeout_ms"].as_i64.should eq(1_234)
  end

  it "polls an empty queue without error (the atomic claim returns no task, never a nil reply)" do
    gateway = new_gateway
    reply = gateway.poll_tasks(Sdk::PollTasksRequest.new(worker_id: "w1", task_queues: ["nothing-here-q"], max_tasks: 5))
    reply.tasks.should be_empty
  end

  it "registers a code-declared job schedule through POST /sdk/schedules, idempotent by name" do
    body = {name: "nightly-report", kind: "job", every: "5 minutes", queue: "reports", job_type: "GenerateReportJob", payload: {k: 1}}
    first = ApiSpec.post("/api/v1/sdk/schedules", body, headers: ApiSpec::HEADER, on: AccessSpec.api)
    first.status.should eq(200)
    first.json["kind"].as_s.should eq("job")
    first.json["created"].as_bool.should be_true

    again = ApiSpec.post("/api/v1/sdk/schedules", body, headers: ApiSpec::HEADER, on: AccessSpec.api)
    again.json["created"].as_bool.should be_false # idempotent by name

    stored = JoobQUI::Schedules::SdkStore.new(ApiSpec.store.redis).get("nightly-report").not_nil!
    stored.job_type.should eq("GenerateReportJob")
    stored.queue.should eq("reports")
    JoobQUI::Schedules::SdkStore.new(ApiSpec.store.redis).definitions.map(&.name).should contain("nightly-report")
  end

  it "registers a code-declared workflow schedule and refuses a viewer" do
    body = {name: "digest-wf", kind: "workflow", cron: "0 9 * * *", workflow: "DigestWorkflow", task_queue: "wf-q"}
    ok = ApiSpec.post("/api/v1/sdk/schedules", body, headers: ApiSpec::HEADER, on: AccessSpec.api)
    ok.status.should eq(200)
    ok.json["kind"].as_s.should eq("workflow")
    ok.json["created"].as_bool.should be_true

    # Operator role is required: a signed-out/viewer caller is refused before the action.
    ApiSpec.post("/api/v1/sdk/schedules", body, headers: {} of String => String, on: AccessSpec.api).status.should eq(401)
  end

  it "requires exactly one of cron or every" do
    ApiSpec.post("/api/v1/sdk/schedules", {name: "x", kind: "job", queue: "q", job_type: "J"},
      headers: ApiSpec::HEADER, on: AccessSpec.api).status.should eq(422)
    ApiSpec.post("/api/v1/sdk/schedules", {name: "x", kind: "job", cron: "* * * * *", every: "5 minutes", queue: "q", job_type: "J"},
      headers: ApiSpec::HEADER, on: AccessSpec.api).status.should eq(422)
  end

  it "starts a scheduled SDK workflow and hands the run to an SDK worker" do
    redis = ApiSpec.store.redis
    # An SDK worker registers the workflow's blueprint (its task queue is "sched-wf-q").
    ApiSpec.post("/api/v1/sdk/blueprints", {
      name: "SchedWf", sdk_language: "go",
      blueprint: {task_queue: "sched-wf-q", nodes: [{name: "a", kind: "step"}]},
    }, headers: ApiSpec::HEADER, on: AccessSpec.api).status.should eq(200)

    # A schedule client that hands scheduled SDK runs to a worker (as the server wires for the engine scheduler).
    workflows = JoobQPro::Workflows::Store.new(redis)
    blueprints = JoobQUI::Api::SdkBlueprints.new(redis)
    notifier = JoobQUI::Api::SdkNotify.new(redis, -> { JoobQUI::RedisConfig.current.client })
    tasks = JoobQUI::Api::SdkWorkflowTasks.new(redis, notifier, blueprints)
    client = JoobQUI::Api::SdkScheduleClient.new(workflows, tasks)
    schedules = JoobQPro::Workflows::Schedules.new(workflows, client)
    schedules.create(JoobQPro::Workflows::Schedule.new("schedwf", "SchedWf", cron: "0 9 * * *"))

    launched = schedules.trigger("schedwf")
    launched.outcome.started?.should be_true
    run_id = launched.workflow_id.not_nil!

    # The orchestration task landed on the blueprint's task queue; an SDK worker poll claims it as a workflow task.
    redis.llen("sched-wf-q").should eq(1)
    task = new_gateway.poll_tasks(Sdk::PollTasksRequest.new(worker_id: "sdk-w", task_queues: ["sched-wf-q"], max_tasks: 1)).tasks.first
    task.kind.should eq("workflow")
    task.workflow_id.should eq(run_id)
  end
end
