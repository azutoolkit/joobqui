require "./workflow_support"

# JoobQ 0.6+ returns a processing list to its queue when no live owner holds it (`Queue#start`, the expired-job
# reaper). An SDK lease is the gateway's to recover (its sweeper, from the lease record): JoobQ must never see it.
private alias Sdk = JoobQUI::Api::Endpoints::Sdk
private alias Gateway = JoobQUI::Api::Resources::SdkGateway

private def leasing_gateway : Gateway
  workflows = JoobQPro::Workflows::Store.new(ApiSpec.store.redis)
  Gateway.new(ApiSpec.store, workflows, JoobQPro::Workflows::Client.new(workflows))
end

private def lease_one(gateway : Gateway, queue : String) : String
  reply = ApiSpec.post("/api/v1/sdk/jobs", {queue: queue, job_type: "T", payload: {a: 1}, max_retries: 2},
    headers: ApiSpec::HEADER, on: AccessSpec.api)
  reply.status.should eq(201)
  poll = gateway.poll_tasks(Sdk::PollTasksRequest.new(worker_id: "w1", task_queues: [queue], max_tasks: 1))
  poll.tasks.size.should eq(1)
  poll.tasks.first.lease_token
end

describe "SDK leases and JoobQ's processing-list recovery" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "keeps a live lease out of JoobQ's start-up and reaper recovery" do
    gateway = leasing_gateway
    lease_one(gateway, "lease-q")

    # What a starting 0.7 process (include_self) and its periodic reaper do for a queue.
    ApiSpec.store.move_job_back_to_queue("lease-q", include_self: true).should be_false
    ApiSpec.store.recover_orphaned_processing("lease-q").should eq(0)

    ApiSpec.store.queue_size("lease-q").should eq(0)
    ApiSpec.store.redis.zcard(Gateway::LEASES).should eq(1)
  end

  it "recovers an expired lease exactly once, whoever sweeps" do
    gateway = leasing_gateway
    lease_one(gateway, "expire-q")
    later = Time.utc.to_unix_ms + 120_000

    # Every gateway was down: a starting JoobQ process recovers the queue first, then two gateway instances sweep.
    ApiSpec.store.recover_orphaned_processing("expire-q", include_self: true)
    gateway.reap_expired_leases(later).should eq(1)
    leasing_gateway.reap_expired_leases(later).should eq(0)

    ApiSpec.store.queue_size("expire-q").should eq(1)
    ApiSpec.store.redis.zcard(Gateway::LEASES).should eq(0)
  end

  it "counts a live lease as processing on its queue, and takes it off once settled" do
    gateway = leasing_gateway
    token = lease_one(gateway, "default")
    processing = -> { ApiSpec.get("/api/v1/queues")["items"].as_a.find!(&.["name"].==("default"))["processing"].as_i }
    processing.call.should eq(1)

    gateway.complete_task(token, Sdk::CompleteTaskRequest.new(worker_id: "w1"))
    ApiSpec.store.redis.llen(Gateway::PROCESSING_PREFIX + "default").should eq(0)
    processing.call.should eq(0)
  end
end
