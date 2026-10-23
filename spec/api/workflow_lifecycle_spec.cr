require "./workflow_support"

private def runs_of(reply : ApiSpec::Reply) : Array(String)
  reply["items"].as_a.map { |item| item["id"].as_s }
end

private def events_of(id : String) : Array(JSON::Any)
  WfSpec.get("/api/v1/workflows/#{id}/history")["items"].as_a
end

describe "workflow lifecycle API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    WfSpec.register(WfSpec.ledger, WfSpec.updatable)
  end

  describe "continue-as-new and the chain of runs" do
    it "closes the open run and starts its successor with the same input, linked both ways" do
      WfSpec.start(id: "chain", input: {order: 7})

      reply = WfSpec.post("/api/v1/workflows/chain/continue-as-new")

      reply.status.should eq(201)
      {reply["id"].as_s, reply["run"].as_i, reply["root_id"].as_s, reply["continued_from"].as_s, reply["status"].as_s}.should eq({"chain--r2", 2, "chain", "chain", "running"})
      first = WfSpec.get("/api/v1/workflows/chain")
      {first["status"].as_s, first["continued_to"].as_s, first["run"].as_i}.should eq({"continued_as_new", "chain--r2", 1})
      first["closed_at"].as_i64.should be > 0
      WfSpec.get("/api/v1/workflows/chain--r2")["input"]["order"].as_i.should eq(7)
      events_of("chain").last["type"].as_s.should eq("workflow_continued_as_new")
    end

    it "takes a new input, and lists the whole chain from any run of it" do
      WfSpec.start(id: "chain", input: {order: 7})
      WfSpec.post("/api/v1/workflows/chain/continue-as-new", {input: {order: 8}})
      WfSpec.post("/api/v1/workflows/chain--r2/continue-as-new")

      from_first = WfSpec.get("/api/v1/workflows/chain/runs")
      from_last = WfSpec.get("/api/v1/workflows/chain--r3/runs")

      runs_of(from_first).should eq(["chain", "chain--r2", "chain--r3"])
      from_last.json.should eq(from_first.json)
      from_first["items"].as_a.map { |item| item["run"].as_i }.should eq([1, 2, 3])
      from_first["items"].as_a.map { |item| item["status"].as_s }.should eq(["continued_as_new", "continued_as_new", "running"])
      from_first["items"].as_a.map { |item| item["current"].as_bool }.should eq([false, false, true])
      from_first["truncated"].as_bool.should be_false
      WfSpec.get("/api/v1/workflows/chain--r3")["input"]["order"].as_i.should eq(8)
    end

    it "lists a run that never continued as a chain of one, and refuses an unknown run" do
      WfSpec.start(id: "solo")

      WfSpec.get("/api/v1/workflows/solo/runs")["items"].as_a.size.should eq(1)
      WfSpec.get("/api/v1/workflows/ghost/runs").status.should eq(404)
    end

    it "refuses a finished run, a run that already continued, an unknown run and a viewer, and is audited without the input" do
      WfSpec.start(id: "chain")
      WfSpec.start(id: "done")
      WfSpec.post("/api/v1/workflows/done/terminate")

      WfSpec.post("/api/v1/workflows/done/continue-as-new").status.should eq(409)
      WfSpec.post("/api/v1/workflows/ghost/continue-as-new").status.should eq(404)
      WfSpec.post("/api/v1/workflows/chain/continue-as-new", nil, WfSpec.signed_in(JoobQUI::Api::Role::Viewer)).status.should eq(403)
      WfSpec.post("/api/v1/workflows/chain/continue-as-new", {input: {secret_thing: "private-input-value"}}).status.should eq(201)
      WfSpec.post("/api/v1/workflows/chain/continue-as-new").status.should eq(409)

      rows = WfSpec.audit.select { |row| row.first == "workflow.continue_as_new" }
      rows.map { |row| {row[1], row[3]} }.should eq([{"done", "failure"}, {"ghost", "failure"}, {"chain", "success"}, {"chain", "failure"}])
      rows.to_s.should_not contain("private-input-value")
    end

    it "treats the closed run as finished: it cannot be ended, re-driven or signalled blindly, and the answer names the successor" do
      WfSpec.start(id: "chain")
      WfSpec.post("/api/v1/workflows/chain/continue-as-new")

      terminate = WfSpec.post("/api/v1/workflows/chain/terminate")
      cancel = WfSpec.post("/api/v1/workflows/chain/cancel")
      redrive = WfSpec.post("/api/v1/workflows/chain/redrive")

      {terminate.status, cancel.status, redrive.status}.should eq({409, 409, 409})
      terminate["error"]["message"].as_s.should contain("chain--r2")
      WfSpec.post("/api/v1/workflows/chain--r2/continue-as-new")
      WfSpec.post("/api/v1/workflows/chain/terminate")["error"]["message"].as_s.should contain("chain--r3") # the open end, not the next hop
      WfSpec.get("/api/v1/workflows/chain--r3")["status"].as_s.should eq("running")
      WfSpec.get("/api/v1/workflows/chain-redrive").status.should eq(404)
      WfSpec.post("/api/v1/workflows/chain--r3/terminate").status.should eq(204)
    end

    it "carries a signal sent to the closed run into the open one" do
      WfSpec.start(id: "chain")
      WfSpec.post("/api/v1/workflows/chain/continue-as-new")

      WfSpec.post("/api/v1/workflows/chain/signal", {name: "approve", payload: {by: "ops"}}).status.should eq(204)

      events_of("chain--r2").map { |event| event["type"].as_s }.should contain("signal_received")
    end

    it "filters the list by the new status, and counts the closed run as conflicted in a bulk call" do
      WfSpec.start(id: "chain")
      WfSpec.post("/api/v1/workflows/chain/continue-as-new")

      listed = WfSpec.get("/api/v1/workflows?status=continued_as_new")
      bulk = WfSpec.post("/api/v1/workflows/bulk", {action: "terminate", ids: ["chain", "chain--r2"]})
      redriven = WfSpec.post("/api/v1/workflows/bulk", {action: "redrive", ids: ["chain"]})

      listed["items"].as_a.map { |item| item["id"].as_s }.should eq(["chain"])
      bulk["succeeded"].as_i.should eq(1)
      bulk["conflicted"].as_a.map { |item| item["id"].as_s }.should eq(["chain"])
      redriven["conflicted"].as_a.size.should eq(1)
      WfSpec.get("/api/v1/workflows/chain-redrive").status.should eq(404)
    end

    it "moves an attribute change sent to the closed run onto the open one" do
      WfSpec.attributes
      WfSpec.start(id: "chain", attributes: {total: 1})
      WfSpec.post("/api/v1/workflows/chain/continue-as-new")

      reply = WfSpec.post("/api/v1/workflows/chain/attributes", {set: {total: 2}})

      reply["id"].as_s.should eq("chain--r2")
      reply["attributes"]["total"].as_i.should eq(2)
      WfSpec.get("/api/v1/workflows?eq=total:2")["items"].as_a.map { |item| item["id"].as_s }.should eq(["chain--r2"])
    end
  end

  describe "replay" do
    it "replays a run against the definition registered now" do
      WfSpec.start(id: "r-1")
      WfSpec.decide

      reply = WfSpec.post("/api/v1/workflows/r-1/replay")

      reply.status.should eq(200)
      reply["ok"].as_bool.should be_true
      reply["events"].as_i.should be >= 2
      reply["status"].as_s.should eq("running")
      reply["divergence"].raw.should be_nil
    end

    it "reports a divergence as an answer, with the events masked, when the code changed under the run" do
      WfSpec.start(id: "r-1", input: {api_token: "tok-live-1"})
      WfSpec.decide
      WfSpec.register(WfSpec::Engine::Definition.new("ledger", [WfSpec::Engine::Step.signal("approved", "approve")]).validate!)

      reply = WfSpec.post("/api/v1/workflows/r-1/replay")

      reply.status.should eq(200)
      reply["ok"].as_bool.should be_false
      divergence = reply["divergence"]
      divergence["kind"].as_s.should_not be_empty
      divergence["reason"].as_s.should_not be_empty
      divergence["index"].as_i.should be >= 0
      divergence["seq"].as_i.should eq(divergence["index"].as_i + 1)
      reply.body.should_not contain("tok-live-1")
    end

    it "does not pass on the library's wording of a mismatch, which can end in the middle of a secret" do
      step = ->(activity : String) do
        JoobQPro::Workflows::Definition.new("charger", [JoobQPro::Workflows::Step.activity("charge", activity,
          input: JSON.parse(%({"api_token":"${input.token}","amount":"${input.amount}"})))]).validate!
      end
      WfSpec.register(step.call("ChargeCard"))
      secret = "tok-live-" + "AbCdEfGh" * 30
      WfSpec.start("charger", id: "r-3", input: {token: secret, amount: 5})
      WfSpec.decide
      WfSpec.register(step.call("RefundCard"))

      reply = WfSpec.post("/api/v1/workflows/r-3/replay")

      reply["ok"].as_bool.should be_false
      reason = reply["divergence"]["reason"].as_s
      reason.should eq("history has step_scheduled(charge#1) but the code decides step_scheduled(charge#1), with other content")
      reply.body.should_not contain("tok-live-")
      reply["divergence"]["recorded"]["data"]["input"]["api_token"].as_s.should eq("[redacted]")
      reply["divergence"]["expected"]["data"]["activity"].as_s.should eq("RefundCard")
    end

    it "refuses an unknown run and a viewer" do
      WfSpec.start(id: "r-1")

      WfSpec.post("/api/v1/workflows/ghost/replay").status.should eq(404)
      WfSpec.post("/api/v1/workflows/r-1/replay", nil, WfSpec.signed_in(JoobQUI::Api::Role::Viewer)).status.should eq(403)
    end
  end

  describe "migration" do
    # The signal step is renamed: a run that already scheduled the old one cannot move to the new code.
    renamed = -> { WfSpec::Engine::Definition.new("ledger", [WfSpec::Engine::Step.signal("approved", "approve")]).validate! }
    extended = -> { WfSpec::Engine::Definition.new("ledger", [WfSpec::Engine::Step.signal("approval", "approve"), WfSpec::Engine::Step.timer("later", 60_000_i64, ["approval"])]).validate! }

    it "moves an open run onto the latest definition after a clean replay" do
      WfSpec.start(id: "m-1")
      before = WfSpec.get("/api/v1/workflows/m-1")["def_hash"].as_s
      WfSpec.register(extended.call)

      reply = WfSpec.post("/api/v1/workflows/m-1/migrate")

      reply.status.should eq(200)
      reply["migrated"].as_bool.should be_true
      reply["from"].as_s.should eq(before)
      reply["to"].as_s.should eq(extended.call.hash_id)
      reply["replay"]["ok"].as_bool.should be_true
      WfSpec.get("/api/v1/workflows/m-1")["def_hash"].as_s.should eq(reply["to"].as_s)
      events_of("m-1").last["type"].as_s.should eq("definition_changed")
      WfSpec.audit.last.should eq({"workflow.migrate", "m-1", "migrated", "success"})
    end

    it "leaves a run alone when the new code would have decided differently, and only an admin can force it" do
      WfSpec.start(id: "m-2")
      WfSpec.decide
      before = WfSpec.get("/api/v1/workflows/m-2")["def_hash"].as_s
      WfSpec.register(renamed.call)

      refused = WfSpec.post("/api/v1/workflows/m-2/migrate")
      operator_force = WfSpec.post("/api/v1/workflows/m-2/migrate", {force: true})

      refused.status.should eq(200)
      refused["migrated"].as_bool.should be_false
      refused["replay"]["ok"].as_bool.should be_false
      refused["replay"]["divergence"]["reason"].as_s.should_not be_empty
      operator_force.status.should eq(403)
      operator_force["error"]["code"].as_s.should eq("forbidden_role")
      WfSpec.get("/api/v1/workflows/m-2")["def_hash"].as_s.should eq(before)

      forced = WfSpec.post("/api/v1/workflows/m-2/migrate", {force: true}, WfSpec::ADMIN)
      forced["migrated"].as_bool.should be_true
      WfSpec.get("/api/v1/workflows/m-2")["def_hash"].as_s.should eq(renamed.call.hash_id)
      WfSpec.audit.last.should eq({"workflow.migrate", "m-2", "force, migrated", "success"})
    end

    it "only replays on a dry run, even when the replay is clean" do
      WfSpec.start(id: "m-3")
      before = WfSpec.get("/api/v1/workflows/m-3")["def_hash"].as_s
      WfSpec.register(extended.call)

      reply = WfSpec.post("/api/v1/workflows/m-3/migrate", {dry_run: true})

      reply["migrated"].as_bool.should be_false
      reply["from"].as_s.should eq(before)
      reply["to"].as_s.should eq(extended.call.hash_id)
      reply["replay"]["ok"].as_bool.should be_true
      WfSpec.get("/api/v1/workflows/m-3")["def_hash"].as_s.should eq(before)
    end

    it "does not move a finished run, and refuses an unknown run, a viewer and bad flags" do
      WfSpec.start(id: "m-4")
      WfSpec.post("/api/v1/workflows/m-4/terminate")
      WfSpec.register(extended.call)

      WfSpec.post("/api/v1/workflows/m-4/migrate")["migrated"].as_bool.should be_false
      WfSpec.post("/api/v1/workflows/ghost/migrate").status.should eq(404)
      WfSpec.post("/api/v1/workflows/m-4/migrate", nil, WfSpec.signed_in(JoobQUI::Api::Role::Viewer)).status.should eq(403)
      WfSpec.post("/api/v1/workflows/m-4/migrate", {force: "yes"}).status.should eq(422)
    end
  end

  describe "updates" do
    it "answers a rejected update as an outcome, not an error" do
      WfSpec.start("updatable", id: "up-1")

      refused = WfSpec.post("/api/v1/workflows/up-1/updates/set_zip", {input: {street: "Main"}, update_id: "req-1"})
      unknown = WfSpec.post("/api/v1/workflows/up-1/updates/set_color", {input: {} of String => String})

      refused.status.should eq(200)
      refused.json.as_h.keys.sort.should eq(%w[error message name reason result status update_id])
      {refused["status"].as_s, refused["reason"].as_s, refused["message"].as_s, refused["update_id"].as_s}.should eq({"rejected", "validation_failed", "zip required", "req-1"})
      {unknown.status, unknown["status"].as_s, unknown["reason"].as_s}.should eq({200, "rejected", "unknown_update"})
    end

    it "returns the result of a completed update with secret-looking keys masked, and the same outcome for a reused update id" do
      WfSpec.start("updatable", id: "up-2")

      WfSpec.orchestrating do
        first = WfSpec.post("/api/v1/workflows/up-2/updates/set_zip", {input: {zip: "10001", api_token: "tok-live-1"}, update_id: "req-2"})
        again = WfSpec.post("/api/v1/workflows/up-2/updates/set_zip", {input: {zip: "99999"}, update_id: "req-2"})

        first.status.should eq(200)
        {first["status"].as_s, first["result"]["zip"].as_s, first["result"]["api_token"].as_s}.should eq({"completed", "10001", "[redacted]"})
        again.json.should eq(first.json)
      end
      detail = WfSpec.get("/api/v1/workflows/up-2")
      detail["updates"].as_a.size.should eq(1)
      update = detail["updates"][0]
      {update["id"].as_s, update["name"].as_s, update["status"].as_s}.should eq({"req-2", "set_zip", "completed"})
      update["input"]["api_token"].as_s.should eq("[redacted]")
      update["accepted_at"].as_i64.should be > 0
      types = events_of("up-2").map { |event| event["type"].as_s }
      types.select(&.starts_with?("update_")).should eq(["update_accepted", "update_completed"])
      WfSpec.get("/api/v1/workflows/up-2/history").body.should_not contain("tok-live-1")
      WfSpec.get("/api/v1/workflows/up-2/updates/req-2")["status"].as_s.should eq("completed")
      WfSpec.get("/api/v1/workflows/up-2/updates/req-2").body.should_not contain("tok-live-1")
    end

    it "answers 202 when no answer comes in time, and the update goes on to complete" do
      WfSpec.start("updatable", id: "up-3")

      pending = WfSpec.post("/api/v1/workflows/up-3/updates/set_zip", {input: {zip: "10001"}, update_id: "req-3", timeout_ms: 100})

      pending.status.should eq(202)
      {pending["status"].as_s, pending["update_id"].as_s, pending["name"].as_s}.should eq({"accepted", "req-3", "set_zip"})
      pending["result"].raw.should be_nil
      WfSpec.get("/api/v1/workflows/up-3/updates/req-3")["status"].as_s.should eq("accepted")

      WfSpec.decide

      WfSpec.get("/api/v1/workflows/up-3/updates/req-3")["status"].as_s.should eq("completed")
      WfSpec.post("/api/v1/workflows/up-3/updates/set_zip", {input: {zip: "other"}, update_id: "req-3"})["result"]["zip"].as_s.should eq("10001")
    end

    it "generates an update id when none is given, and returns it" do
      WfSpec.start("updatable", id: "up-4")

      reply = WfSpec.post("/api/v1/workflows/up-4/updates/set_zip", {input: {} of String => String})

      reply["update_id"].as_s.should_not be_empty
      WfSpec.get("/api/v1/workflows/up-4/updates/#{reply["update_id"].as_s}")["status"].as_s.should eq("rejected")
    end

    it "refuses an unknown run, bad names, ids and timeouts, an update to a finished run, and a viewer" do
      WfSpec.start("updatable", id: "up-5")

      WfSpec.post("/api/v1/workflows/ghost/updates/set_zip", {input: {zip: "1"}}).status.should eq(404)
      WfSpec.post("/api/v1/workflows/up-5/updates/bad%20name", {input: {} of String => String}).status.should eq(422)
      WfSpec.post("/api/v1/workflows/up-5/updates/set_zip", {input: {} of String => String, update_id: "bad id"}).status.should eq(422)
      WfSpec.post("/api/v1/workflows/up-5/updates/set_zip", {input: {} of String => String, timeout_ms: 50}).status.should eq(422)
      WfSpec.post("/api/v1/workflows/up-5/updates/set_zip", {input: {} of String => String, timeout_ms: 31_000}).status.should eq(422)
      WfSpec.post("/api/v1/workflows/up-5/updates/set_zip", {input: {} of String => String, timeout_ms: "soon"}).status.should eq(422)
      WfSpec.post("/api/v1/workflows/up-5/updates/set_zip", {input: {zip: "1"}}, WfSpec.signed_in(JoobQUI::Api::Role::Viewer)).status.should eq(403)
      WfSpec.post("/api/v1/workflows/up-5/terminate")

      closed = WfSpec.post("/api/v1/workflows/up-5/updates/set_zip", {input: {zip: "1"}})
      {closed.status, closed["status"].as_s, closed["reason"].as_s}.should eq({200, "rejected", "workflow_closed"})
      WfSpec.get("/api/v1/workflows/up-5/updates/never-sent").status.should eq(404)
      WfSpec.get("/api/v1/workflows/ghost/updates/x").status.should eq(404)
    end

    it "audits the run, the update name, the update id and the outcome, never the input" do
      WfSpec.start("updatable", id: "up-6")

      WfSpec.post("/api/v1/workflows/up-6/updates/set_zip", {input: {zip: "private-zip-value"}, update_id: "req-6", timeout_ms: 100})
      WfSpec.post("/api/v1/workflows/up-6/updates/set_zip", {input: {} of String => String, update_id: "req-7"})

      rows = WfSpec.audit.select { |row| row.first == "workflow.update" }
      rows.size.should eq(2)
      rows.each { |row| row[1].should eq("up-6 set_zip") }
      rows.map { |row| row[2] }.should eq(["update_id req-6: still running", "update_id req-7: rejected"])
      rows.to_s.should_not contain("private-zip-value")
    end
  end

  describe "limits" do
    # Calls the action of a route of a resource built with the given limits, as the handler would.
    call = ->(lifecycle : JoobQUI::Api::Resources::WorkflowLifecycle, path : String, body : String?) do
      router = JoobQUI::Api::Router.new
      lifecycle.routes(router)
      action, params, _, _ = router.route("POST", path)
      context = HTTP::Server::Context.new(HTTP::Request.new("POST", path, body: body), HTTP::Server::Response.new(IO::Memory.new))
      action.call(JoobQUI::Api::Request.new(context, params))
    end
    built = ->(max_waiting : Int32, max_events : Int32) do
      store = WfSpec.engine
      client = WfSpec::Engine::Client.new(store)
      presenter = JoobQUI::Api::Resources::WorkflowPresenter.new(WfSpec::Engine::DefinitionCache.new(store))
      JoobQUI::Api::Resources::WorkflowLifecycle.new(client, store, presenter, max_waiting, max_events)
    end

    it "lets only a few updates wait at once, and frees the place when one is answered" do
      WfSpec.start("updatable", id: "lim-1")
      lifecycle = built.call(1, 20_000)
      body = {input: {zip: "1"}, timeout_ms: 100}.to_json

      first = call.call(lifecycle, "/workflows/lim-1/updates/set_zip", body)
      second = call.call(lifecycle, "/workflows/lim-1/updates/set_zip", body)

      {first.status, second.status}.should eq({202, 202}) # each waited alone for its 100 ms, and released its place
      full = built.call(0, 20_000)
      expect_raises(JoobQUI::Api::TooManyRequests) { call.call(full, "/workflows/lim-1/updates/set_zip", body) }
    end

    it "refuses to replay or migrate a history over its limit" do
      WfSpec.start(id: "lim-2")
      WfSpec.decide
      small = built.call(16, 1)

      expect_raises(JoobQUI::Api::Invalid, /at most 1/) { call.call(small, "/workflows/lim-2/replay", nil) }
      expect_raises(JoobQUI::Api::Invalid, /at most 1/) { call.call(small, "/workflows/lim-2/migrate", nil) }
      call.call(built.call(16, 20_000), "/workflows/lim-2/replay", nil).status.should eq(200)
    end
  end

  describe "bounds on the heavy and the shared calls" do
    run = ->(resource : JoobQUI::Api::Resources::WorkflowLifecycle, method : String, path : String, body : String?) do
      router = JoobQUI::Api::Router.new
      resource.routes(router)
      action, params, _, _ = router.route(method, path)
      context = HTTP::Server::Context.new(HTTP::Request.new(method, path, body: body), HTTP::Server::Response.new(IO::Memory.new))
      request = JoobQUI::Api::Request.new(context, params)
      request.principal = JoobQUI::Api::Principal.new("spec", cookie: false, role: JoobQUI::Api::Role::Admin)
      action.call(request)
    end
    built = ->(waiting : Int32, heavy : Int32, bytes : Int64) do
      store = WfSpec.engine
      JoobQUI::Api::Resources::WorkflowLifecycle.new(WfSpec::Engine::Client.new(store), store,
        JoobQUI::Api::Resources::WorkflowPresenter.new(WfSpec::Engine::DefinitionCache.new(store)), waiting, 20_000, heavy, bytes,
        JoobQUI::Api::LoginThrottle.new(limit: 2, window: 1.minute))
    end

    it "lets only so many replays and migrations run at once, and says when to come back" do
      WfSpec.start(id: "b-1")

      %w[replay migrate].each do |what|
        error = expect_raises(JoobQUI::Api::TooManyRequests) { run.call(built.call(16, 0, 8_000_000_i64), "POST", "/workflows/b-1/#{what}", nil) }
        error.retry_after.should be > 0
      end
      run.call(built.call(16, 1, 8_000_000_i64), "POST", "/workflows/b-1/replay", nil).status.should eq(200)
    end

    it "gives the place back after a replay that fails, so one bad run cannot use the places up" do
      WfSpec.start(id: "b-2")
      resource = built.call(16, 1, 8_000_000_i64)

      3.times { expect_raises(JoobQUI::Api::NotFound) { run.call(resource, "POST", "/workflows/ghost/replay", nil) } }

      run.call(resource, "POST", "/workflows/b-2/replay", nil).status.should eq(200)
    end

    it "refuses a history larger than its byte bound" do
      WfSpec.start(id: "b-3", input: {note: "x" * 2000})

      expect_raises(JoobQUI::Api::Invalid, /bytes/) { run.call(built.call(16, 2, 100_i64), "POST", "/workflows/b-3/replay", nil) }
      expect_raises(JoobQUI::Api::Invalid, /bytes/) { run.call(built.call(16, 2, 100_i64), "POST", "/workflows/b-3/migrate", nil) }
    end

    it "keeps the cap on waiting updates when many requests arrive together" do
      WfSpec.start("updatable", id: "b-4")
      resource = built.call(2, 2, 8_000_000_i64)
      results = ::Channel(String).new(8)
      body = {input: {zip: "1"}, timeout_ms: 400}.to_json

      8.times do
        spawn do
          results.send(run.call(resource, "POST", "/workflows/b-4/updates/set_zip", body).status.to_s)
        rescue JoobQUI::Api::TooManyRequests
          results.send("429")
        rescue ex
          results.send("error: #{ex.message}")
        end
      end
      seen = Array.new(8) { results.receive }

      seen.tally.should eq({"202" => 2, "429" => 6}) # two waited out their 400 ms; the other six were turned away at once
    end

    it "limits how often one client lists chains" do
      WfSpec.start(id: "b-5")
      resource = built.call(16, 2, 8_000_000_i64)

      2.times { run.call(resource, "GET", "/workflows/b-5/runs", nil).status.should eq(200) }
      expect_raises(JoobQUI::Api::TooManyRequests) { run.call(resource, "GET", "/workflows/b-5/runs", nil) }
    end

    it "limits how often one client searches by attribute" do
      WfSpec.attributes
      WfSpec.start(id: "b-6", attributes: {customer: "acme"})
      store = WfSpec.engine
      client = WfSpec::Engine::Client.new(store)
      resource = JoobQUI::Api::Resources::Workflows.new(client, store, JoobQUI::Api::Resources::WorkflowPresenter.new(WfSpec::Engine::DefinitionCache.new(store)),
        JoobQUI::Api::LoginThrottle.new(limit: 2, window: 1.minute))
      router = JoobQUI::Api::Router.new
      resource.routes(router)
      search = -> do
        path = "/workflows?eq=customer:acme"
        action, params, _, _ = router.route("GET", "/workflows")
        context = HTTP::Server::Context.new(HTTP::Request.new("GET", path), HTTP::Server::Response.new(IO::Memory.new))
        action.call(JoobQUI::Api::Request.new(context, params))
      end

      2.times { search.call.status.should eq(200) }
      expect_raises(JoobQUI::Api::TooManyRequests) { search.call }
    end
  end

  describe "the new event types in the live stream" do
    it "masks them like any other workflow event" do
      attributes_event = JSON.parse({workflow_id: "w", event: {seq: 3, ts: 1, type: "search_attributes_upserted", step_id: nil, attempt: nil,
                                                               data: {set: {api_token: "tok-live-9", total: 1}, remove: [] of String}}}.to_json)

      shown = JoobQUI::Api::Stream::Wire.data_of("history.appended", attributes_event.to_json)

      shown.should_not contain("tok-live-9")
      JSON.parse(shown)["event"]["data"]["set"]["total"].as_i.should eq(1)
    end

    it "masks an update's input in the stream" do
      accepted = {workflow_id: "w", event: {seq: 4, ts: 1, type: "update_accepted", data: {update_id: "u", name: "set_zip", input: {password: "hunter2"}}}}.to_json

      JoobQUI::Api::Stream::Wire.data_of("history.appended", accepted).should_not contain("hunter2")
    end
  end
end
