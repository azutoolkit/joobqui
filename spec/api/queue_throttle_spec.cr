require "./access_support"

# A throttle set from the console or the API on a queue the JoobQ configuration does not define (a queue only SDK
# workers serve): the gateway applies it when it hands out tasks.
describe "Queue throttles set from the console" do
  headers = {"Authorization" => "Bearer #{ApiSpec::TOKEN}"}

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
  end

  it "is shown on the queue, limits what the gateway hands out, and can be removed" do
    server = AccessSpec.server
    ApiSpec.call("PUT", "/api/v1/queues/default/throttle", {limit: 1, period_ms: 60_000}.to_json, headers: headers, on: server).status.should eq(204)
    queue = ApiSpec.get("/api/v1/queues", headers: headers, on: server).json["items"].as_a.find! { |q| q["name"].as_s == "default" }
    queue["throttle"].to_json.should eq(%({"limit":1,"period_ms":60000,"source":"console"}))

    3.times { |i| ApiSpec.post("/api/v1/sdk/jobs", {queue: "default", job_type: "T", payload: {i: i}}, headers: headers, on: server) }
    poll = -> do
      ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w1", task_queues: ["default"], max_tasks: 5},
        headers: headers, on: server).json["tasks"].as_a.size
    end
    poll.call.should eq(1) # one task per poll from a throttled queue
    poll.call.should eq(0) # and one claim per period / limit (60 s)

    ApiSpec.call("DELETE", "/api/v1/queues/default/throttle", nil, headers: headers, on: server).status.should eq(204)
    ApiSpec.get("/api/v1/queues", headers: headers, on: server).json["items"].as_a
      .find! { |q| q["name"].as_s == "default" }["throttle"].raw.should be_nil
    poll.call.should eq(2)
  end

  it "applies a changed rate on the next claim, not after the old interval" do
    server = AccessSpec.server
    ApiSpec.call("PUT", "/api/v1/queues/default/throttle", {limit: 1, period_ms: 86_400_000}.to_json, headers: headers, on: server)
    3.times { |i| ApiSpec.post("/api/v1/sdk/jobs", {queue: "default", job_type: "T", payload: {i: i}}, headers: headers, on: server) }
    claim = -> { ApiSpec.post("/api/v1/sdk/tasks/poll", {worker_id: "w1", task_queues: ["default"], max_tasks: 5}, headers: headers, on: server).json["tasks"].as_a.size }
    claim.call.should eq(1)
    claim.call.should eq(0) # one a day
    ApiSpec.call("PUT", "/api/v1/queues/default/throttle", {limit: 100, period_ms: 1_000}.to_json, headers: headers, on: server)
    claim.call.should eq(1) # the old day-long slot is gone
  end

  it "removes a throttle of a queue no worker serves any more (idempotent)" do
    server = AccessSpec.server
    ApiSpec.call("DELETE", "/api/v1/queues/gone-q/throttle", nil, headers: headers, on: server).status.should eq(204)
  end

  it "refuses bad values and unknown queues" do
    server = AccessSpec.server
    ApiSpec.call("PUT", "/api/v1/queues/default/throttle", {limit: 0, period_ms: 60_000}.to_json, headers: headers, on: server).status.should eq(422)
    ApiSpec.call("PUT", "/api/v1/queues/default/throttle", {limit: 5, period_ms: 10}.to_json, headers: headers, on: server).status.should eq(422)
    ApiSpec.call("PUT", "/api/v1/queues/nope/throttle", {limit: 5, period_ms: 60_000}.to_json, headers: headers, on: server).status.should eq(404)
  end
end
