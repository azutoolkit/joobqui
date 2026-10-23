require "./support"

private def start(input = {source: "spec"}, id : String? = nil) : JSON::Any
  body = {name: "smoke-test", input: input}
  ApiSpec.post("/api/v1/workflows", id ? body.merge({id: id}) : body).json
end

describe "workflows API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    ApiSpec.server.register(JoobQUI::Workflows.smoke_test) # the reset wiped the published definition
  end

  describe "starting" do
    it "starts a run and returns its summary" do
      reply = ApiSpec.post("/api/v1/workflows", {name: "smoke-test", input: {source: "spec"}})

      reply.status.should eq(201)
      run = reply.json
      run["name"].as_s.should eq("smoke-test")
      run["status"].as_s.should eq("running")
      run["steps_total"].as_i.should eq(3)
      run["steps_done"].as_i.should eq(0)
      run["parent_id"].raw.should be_nil
      run["closed_at"].raw.should be_nil
      run["def_hash"].as_s.should_not be_empty
    end

    it "is idempotent for a caller-chosen id" do
      a = start(id: "order-7")
      b = start(id: "order-7")

      a["id"].as_s.should eq("order-7")
      b["seq"].as_i.should eq(a["seq"].as_i)
      ApiSpec.get("/api/v1/workflows")["items"].as_a.size.should eq(1)
    end

    it "answers 200 for a known id, and 409 when the id belongs to another workflow" do
      first = ApiSpec.post("/api/v1/workflows", {name: "smoke-test", id: "dup-1"})
      again = ApiSpec.post("/api/v1/workflows", {name: "smoke-test", id: "dup-1"})

      {first.status, again.status}.should eq({201, 200})
      ApiSpec.post("/api/v1/workflows", {name: "other", id: "dup-1"}).status.should eq(409)
    end

    it "answers 404 for an unregistered workflow and 422 for bad input" do
      ApiSpec.post("/api/v1/workflows", {name: "ghost"}).status.should eq(404)
      ApiSpec.post("/api/v1/workflows", {name: "smoke-test", id: "has/slash"}).status.should eq(422)
      ApiSpec.post("/api/v1/workflows", {input: 1}).status.should eq(422)
    end
  end

  describe "reading" do
    it "describes a run with its steps, dependencies and queries" do
      id = start["id"].as_s

      detail = ApiSpec.get("/api/v1/workflows/#{id}")

      detail.status.should eq(200)
      steps = detail["steps"].as_a
      steps.map { |s| s["id"].as_s }.should eq(["hello", "settle", "done"])
      steps.map { |s| s["kind"].as_s }.should eq(["activity", "timer", "activity"])
      steps.map { |s| s["depends_on"].as_a.map(&.as_s) }.should eq([[] of String, ["hello"], ["settle"]])
      steps.each { |s| s["status"].as_s.should eq("pending") }
      steps.first["max_attempts"].as_i.should eq(1)
      steps.first["error"].raw.should be_nil
      detail["compensations"].as_a.should be_empty
      detail["failure"].raw.should be_nil
      detail["queries"].as_a.map(&.as_s).should contain("state")
      %w[input output cancel_requested cancel_trigger compensating compensation_incomplete].each { |k| detail[k]?.should_not be_nil }
    end

    it "reports a run as compensating only while it is undoing steps" do
      id = start["id"].as_s
      engine = JoobQPro::Workflows::Store.new(ApiSpec.store.redis)
      error = {type: "Boom", message: "boom", retryable: false}
      commit = ->(event : JoobQPro::Workflows::HistoryEvent) do
        state, seq = engine.load(id).not_nil!
        engine.commit(id, state, seq, JoobQPro::Workflows::Store::Change.new([event]))
      end

      commit.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::CompensationStarted, trigger: "failure", error: error))
      ApiSpec.get("/api/v1/workflows/#{id}")["compensating"].as_bool.should be_true

      commit.call(JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::WorkflowFailed, error: error))
      detail = ApiSpec.get("/api/v1/workflows/#{id}")
      detail["status"].as_s.should eq("failed")
      detail["compensating"].as_bool.should be_false
    end

    it "tells a timeout from an operator's cancel, and the first request decides" do
      request = ->(id : String, store : JoobQPro::Workflows::Store, trigger : String) do
        state, seq = store.load(id).not_nil!
        event = JoobQPro::Workflows::HistoryEvent.build(JoobQPro::Workflows::EventType::WorkflowCancelRequested, reason: "spec", trigger: trigger)
        store.commit(id, state, seq, JoobQPro::Workflows::Store::Change.new([event])).ok?.should be_true
      end
      store = JoobQPro::Workflows::Store.new(ApiSpec.store.redis)

      timing_out = start["id"].as_s
      request.call(timing_out, store, "timeout")
      detail = ApiSpec.get("/api/v1/workflows/#{timing_out}")
      detail["cancel_requested"].as_bool.should be_true
      detail["cancel_trigger"].as_s.should eq("timeout")
      request.call(timing_out, store, "cancel") # an operator cancelling a run that is already timing out changes nothing
      ApiSpec.get("/api/v1/workflows/#{timing_out}")["cancel_trigger"].as_s.should eq("timeout")
      ApiSpec.get("/api/v1/workflows/#{timing_out}/history")["items"].as_a.count { |e| e["type"].as_s == "workflow_cancel_requested" }.should eq(2)

      cancelled = start["id"].as_s
      request.call(cancelled, store, "cancel")
      request.call(cancelled, store, "timeout") # and the other way round
      ApiSpec.get("/api/v1/workflows/#{cancelled}")["cancel_trigger"].as_s.should eq("cancel")
    end

    it "validates the history position" do
      id = start["id"].as_s

      ["-1", "x", "9223372036854775807", "10000001"].each do |after|
        ApiSpec.get("/api/v1/workflows/#{id}/history?after_seq=#{after}").status.should eq(422)
      end
    end

    it "serves the history in order, optionally after a position" do
      id = start["id"].as_s

      history = ApiSpec.get("/api/v1/workflows/#{id}/history")["items"].as_a
      history.first["type"].as_s.should eq("workflow_started")
      history.first["seq"].as_i.should eq(1)
      history.first["data"]["name"].as_s.should eq("smoke-test")

      ApiSpec.get("/api/v1/workflows/#{id}/history?after_seq=1")["items"].as_a.size.should eq(history.size - 1)
    end

    it "answers 404 for unknown runs everywhere" do
      ["", "/history", "/steps/x/retry"].each do |tail|
        method = tail.ends_with?("retry") ? "POST" : "GET"
        ApiSpec.call(method, "/api/v1/workflows/ghost#{tail}").status.should eq(404)
      end
      ApiSpec.post("/api/v1/workflows/ghost/signal", {name: "go"}).status.should eq(404)
    end

    it "answers queries, and 404 for an unknown query" do
      id = start["id"].as_s

      ApiSpec.post("/api/v1/workflows/#{id}/query", {name: "state"})["result"]["status"].as_s.should eq("running")
      ApiSpec.post("/api/v1/workflows/#{id}/query", {name: "steps"})["result"].as_h.should be_a(Hash(String, JSON::Any))
      ApiSpec.post("/api/v1/workflows/#{id}/query", {name: "nope"}).status.should eq(404)
    end
  end

  describe "listing" do
    it "does not end the list early when a run's history is gone" do
      ids = (1..5).map { |i| start({n: i}, "run-#{i}")["id"].as_s }
      newest = ApiSpec.get("/api/v1/workflows?limit=5")["items"].as_a.first["id"].as_s
      ApiSpec.store.redis.del(JoobQPro::Workflows::Store.new(ApiSpec.store.redis).key("hist", newest)) # expired or lost

      first = ApiSpec.get("/api/v1/workflows?limit=2")
      first["next_cursor"].raw.should_not be_nil # three more runs are still indexed
      second = ApiSpec.get("/api/v1/workflows?limit=2&cursor=#{first["next_cursor"].as_s}")

      seen = (first["items"].as_a + second["items"].as_a).map { |r| r["id"].as_s }
      seen.should_not contain(newest)
      (seen - ids).should be_empty
      seen.size.should be >= 3
      second["next_cursor"].raw.should_not be_nil
    end

    it "filters by status, name and text, and pages with a cursor" do
      ids = 3.times.map { |i| start(id: "run-#{i}")["id"].as_s }.to_a
      ApiSpec.post("/api/v1/workflows/#{ids[0]}/terminate")

      ApiSpec.get("/api/v1/workflows?status=running")["items"].as_a.size.should eq(2)
      ApiSpec.get("/api/v1/workflows?status=terminated")["items"].as_a.map { |w| w["id"].as_s }.should eq([ids[0]])
      ApiSpec.get("/api/v1/workflows?name=smoke-test")["items"].as_a.size.should eq(3)
      ApiSpec.get("/api/v1/workflows?name=other")["items"].as_a.should be_empty
      ApiSpec.get("/api/v1/workflows?search=RUN-1")["items"].as_a.map { |w| w["id"].as_s }.should eq(["run-1"])
      ApiSpec.get("/api/v1/workflows?status=bogus").status.should eq(422)

      first = ApiSpec.get("/api/v1/workflows?limit=2")
      first["items"].as_a.size.should eq(2)
      rest = ApiSpec.get("/api/v1/workflows?limit=2&cursor=#{first["next_cursor"].as_s}")
      rest["items"].as_a.size.should eq(1)
      rest["next_cursor"].raw.should be_nil
      (first["items"].as_a + rest["items"].as_a).map { |w| w["id"].as_s }.uniq.size.should eq(3)
    end
  end

  describe "operator controls" do
    it "delivers a signal to a running run, and refuses a finished one" do
      id = start["id"].as_s

      ApiSpec.post("/api/v1/workflows/#{id}/signal", {name: "approve", payload: {by: "ada"}}).status.should eq(204)
      types = ApiSpec.get("/api/v1/workflows/#{id}/history")["items"].as_a.map { |e| e["type"].as_s }
      types.should contain("signal_received")

      ApiSpec.post("/api/v1/workflows/#{id}/terminate")
      ApiSpec.post("/api/v1/workflows/#{id}/signal", {name: "approve"}).status.should eq(409)
    end

    it "terminates once, and says so the second time" do
      id = start["id"].as_s

      ApiSpec.post("/api/v1/workflows/#{id}/terminate", {reason: "spec"}).status.should eq(204)
      ApiSpec.get("/api/v1/workflows/#{id}")["status"].as_s.should eq("terminated")
      ApiSpec.get("/api/v1/workflows/#{id}")["closed_at"].as_i64.should be > 0

      again = ApiSpec.post("/api/v1/workflows/#{id}/terminate")
      again.status.should eq(409)
      again["error"]["code"].as_s.should eq("conflict")
    end

    it "requests cancellation" do
      id = start["id"].as_s

      ApiSpec.post("/api/v1/workflows/#{id}/cancel").status.should eq(204)

      detail = ApiSpec.get("/api/v1/workflows/#{id}")
      detail["cancel_requested"].as_bool.should be_true
      detail["cancel_trigger"].as_s.should eq("cancel")
    end

    it "refuses to retry a step that has not failed, and says 404 for a step that does not exist" do
      id = start["id"].as_s

      ApiSpec.post("/api/v1/workflows/#{id}/steps/hello/retry").status.should eq(409)
      missing = ApiSpec.post("/api/v1/workflows/#{id}/steps/nope/retry")
      missing.status.should eq(404)
      missing["error"]["code"].as_s.should eq("not_found")
    end

    it "re-drives only runs that ended without completing, with the same input" do
      id = start({source: "again"})["id"].as_s
      ApiSpec.post("/api/v1/workflows/#{id}/redrive").status.should eq(409) # still running

      ApiSpec.post("/api/v1/workflows/#{id}/terminate")
      reply = ApiSpec.post("/api/v1/workflows/#{id}/redrive")

      reply.status.should eq(201)
      fresh = reply.json
      fresh["id"].as_s.should_not eq(id)
      ApiSpec.get("/api/v1/workflows/#{fresh["id"].as_s}")["input"]["source"].as_s.should eq("again")
    end

    it "re-drives a run once: asking again returns the run it already started" do
      id = start["id"].as_s
      ApiSpec.post("/api/v1/workflows/#{id}/terminate")

      first = ApiSpec.post("/api/v1/workflows/#{id}/redrive")
      second = ApiSpec.post("/api/v1/workflows/#{id}/redrive")

      {first.status, second.status}.should eq({201, 200})
      second["id"].as_s.should eq(first["id"].as_s)
      ApiSpec.get("/api/v1/workflows?name=smoke-test")["items"].as_a.size.should eq(2) # the original and one re-drive
    end

    it "addresses ids that contain characters needing URL encoding" do
      ApiSpec.post("/api/v1/workflows/a%2Fb/terminate").status.should eq(404) # decoded to "a/b", which does not exist
    end
  end

  describe "secrets" do
    it "masks secret-looking values in what a viewer reads" do
      id = start({"password" => "hunter2", "api_key" => "k-9", "note" => "keep", "nested" => {"Token" => "t-1"}}, id: "sec-run")["id"].as_s
      ApiSpec.browser.user = "vera@example.com"
      ApiSpec.browser.role = JoobQUI::Api::Role::Viewer

      detail = ApiSpec.get("/api/v1/workflows/#{id}", headers: {} of String => String)
      history = ApiSpec.get("/api/v1/workflows/#{id}/history", headers: {} of String => String)

      detail.status.should eq(200)
      detail["input"]["note"].as_s.should eq("keep")
      detail["input"]["password"].as_s.should eq("[redacted]")
      [detail.body, history.body].each do |body|
        %w[hunter2 k-9 t-1].each { |secret| body.should_not contain(secret) }
      end
      history.body.should contain("[redacted]")
    end
  end
end
