require "./access_support"

# A job's expires_ms and timeout_ms bind SDK workers as JoobQ's Timeout middleware binds Crystal ones: an expired job is
# dead-lettered instead of run, a run past timeout_ms is failed (with a retry spent) and its worker told to stop.
describe "SDK job deadlines" do
  headers = {"Authorization" => "Bearer #{ApiSpec::TOKEN}"}

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "dead-letters a job that expired before a worker took it, and hands out the next one" do
    server = AccessSpec.server
    old = ApiSpec.post("/api/v1/sdk/jobs", {queue: "deadline-q", job_type: "T", payload: {n: 1}, expires_ms: 1000},
      headers: headers, on: server).json["jid"].as_s
    fresh = ApiSpec.post("/api/v1/sdk/jobs", {queue: "deadline-q", job_type: "T", payload: {n: 2}},
      headers: headers, on: server).json["jid"].as_s
    sleep 1100.milliseconds
    poll = ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w1", task_queues: ["deadline-q"], max_tasks: 5},
      headers: headers, on: server)
    poll.json["tasks"].as_a.map(&.["id"].as_s).should eq([fresh])
    dead = ApiSpec.get("/api/v1/dlq", headers: headers, on: server).json["items"].as_a
    entry = dead.find { |d| d.to_json.includes?(old) }.not_nil!
    entry.to_json.should contain("JobExpired")
  end

  it "runs a delayed job whose delay is longer than its lifetime: the lifetime counts from when it is due" do
    server = AccessSpec.server
    jid = ApiSpec.post("/api/v1/sdk/jobs", {queue: "deadline-q", job_type: "T", payload: {n: 4}, delay_ms: 1500, expires_ms: 1000},
      headers: headers, on: server).json["jid"].as_s
    sleep 1600.milliseconds
    server.sdk_gateway.sweep # promotes the due job
    poll = ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w1", task_queues: ["deadline-q"], max_tasks: 1},
      headers: headers, on: server)
    poll.json["tasks"].as_a.map(&.["id"].as_s).should eq([jid])
  end

  it "fails a run past its timeout_ms: renewals stop at the deadline, then the run fails and spends a retry" do
    server = AccessSpec.server
    jid = ApiSpec.post("/api/v1/sdk/jobs", {queue: "deadline-q", job_type: "T", payload: {n: 3}, timeout_ms: 300, max_retries: 2},
      headers: headers, on: server).json["jid"].as_s
    task = ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w1", task_queues: ["deadline-q"], max_tasks: 1},
      headers: headers, on: server).json["tasks"].as_a.first
    token = task["lease_token"].as_s
    (task["lease_until_ms"].as_i64 - Time.utc.to_unix_ms).should be <= 300 # the lease ends at the deadline
    beat = ApiSpec.post("/api/v1/sdk/tasks/#{token}/heartbeat", {worker_id: "w1", lease_ttl_ms: 30_000},
      headers: headers, on: server).json
    beat["cancel_requested"].as_bool.should be_false                       # still within its time: keep going
    (beat["lease_until_ms"].as_i64 - Time.utc.to_unix_ms).should be <= 300 # not extended to 30 s
    sleep 400.milliseconds
    server.sdk_gateway.reap_expired_leases
    late = ApiSpec.post("/api/v1/sdk/tasks/#{token}/complete", {worker_id: "w1", output: {ok: true}}, headers: headers, on: server)
    late.status.should eq(404)
    again = ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w2", task_queues: ["deadline-q"], max_tasks: 1},
      headers: headers, on: server).json["tasks"].as_a.first
    {again["id"].as_s, again["attempt"].as_i}.should eq({jid, 2})
    raw = ApiSpec.store.redis.lrange("joobqui:sdk:processing:deadline-q", 0, -1).join
    raw.should contain("JobTimeout")
  end

  it "frees the uniqueness lock of a job that expired before it ran" do
    server = AccessSpec.server
    body = {queue: "deadline-q", job_type: "T", payload: {n: 5}, expires_ms: 1000, unique_key: "k-exp", unique_ttl_ms: 600_000, unique_mode: "until_executed"}
    ApiSpec.post("/api/v1/sdk/jobs", body, headers: headers, on: server).json["status"].as_s.should eq("enqueued")
    sleep 1100.milliseconds
    ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w1", task_queues: ["deadline-q"], max_tasks: 1}, headers: headers, on: server)
    ApiSpec.post("/api/v1/sdk/jobs", body, headers: headers, on: server).json["status"].as_s.should eq("enqueued")
  end
end
