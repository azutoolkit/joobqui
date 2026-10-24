require "./workflow_support"

# `review` can be cancelled; `tidy` is shielded cleanup. `hold` is outside any scope and keeps the run open.
private def scoped : WfSpec::Engine::Definition
  WfSpec::Engine::Definition.new("scoped", [
    WfSpec::Engine::Step.signal("approval", "approve", scope: "review"),
    WfSpec::Engine::Step.signal("second", "second", scope: "review"),
    WfSpec::Engine::Step.signal("hold", "release"),
    WfSpec::Engine::Step.signal("wrap", "wrap", scope: "tidy", timeout_ms: 60_000_i64),
  ], scopes: [WfSpec::Engine::Scope.new("review"), WfSpec::Engine::Scope.new("tidy", non_cancellable: true)]).validate!
end

private def cancel_scope(id : String, scope : String, body = nil, headers = WfSpec::OPERATOR) : ApiSpec::Reply
  WfSpec.post("/api/v1/workflows/#{id}/scopes/#{scope}/cancel", body, headers)
end

private def scope_of(id : String, scope : String) : JSON::Any
  WfSpec.get("/api/v1/workflows/#{id}")["scopes"].as_a.find! { |item| item["id"] == scope }
end

private def step_status(id : String, step : String) : String
  WfSpec.get("/api/v1/workflows/#{id}")["steps"].as_a.find! { |item| item["id"] == step }["status"].as_s
end

describe "cancellation scopes API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    WfSpec.register(WfSpec.ledger, scoped)
  end

  describe "the scopes of a run" do
    it "lists the scopes the definition declares, with their steps, before the run has started any" do
      WfSpec.start("scoped", id: "fresh")

      scopes = WfSpec.get("/api/v1/workflows/fresh")["scopes"].as_a

      scopes.map { |item| item["id"].as_s }.should eq(["review", "tidy"])
      review, tidy = scopes
      {review["status"].as_s, review["steps"].as_a.map(&.as_s), review["non_cancellable"].as_bool, review["timeout_ms"].raw, review["cancel_reason"].raw, review["started_at"].raw}
        .should eq({"not_started", ["approval", "second"], false, nil, nil, nil})
      {tidy["non_cancellable"].as_bool, tidy["steps"].as_a.map(&.as_s)}.should eq({true, ["wrap"]})
      WfSpec.get("/api/v1/workflows/fresh")["steps"].as_a.map { |item| item["scope"].raw }.should eq(["review", "review", nil, "tidy"])
    end

    it "shows a scope running once its steps have started, and no scopes for a workflow without any" do
      WfSpec.start("scoped", id: "going")
      WfSpec.start(id: "plain")
      WfSpec.decide

      running = scope_of("going", "review")

      {running["status"].as_s, running["started_at"].as_i64 > 0, running["closed_at"].raw}.should eq({"running", true, nil})
      WfSpec.get("/api/v1/workflows/plain")["scopes"].as_a.should be_empty
      WfSpec.get("/api/v1/workflows/plain")["steps"].as_a.map { |item| item["scope"].raw }.should eq([nil])
    end
  end

  describe "cancelling a scope" do
    it "cancels its steps while the run goes on, and reports the scope as cancelled with who asked and why" do
      WfSpec.start("scoped", id: "cut")
      WfSpec.decide

      reply = cancel_scope("cut", "review", {reason: "customer changed their mind"})
      requested = scope_of("cut", "review")
      3.times { WfSpec.decide }

      reply.status.should eq(204)
      {requested["status"].as_s, requested["cancel_trigger"].as_s}.should eq({"cancelling", "cancel"})
      closed = scope_of("cut", "review")
      {closed["status"].as_s, closed["cancel_reason"].as_s, closed["cancel_trigger"].as_s, closed["compensation_incomplete"].as_bool, closed["failed_compensation"].raw, closed["closed_at"].as_i64 > 0}
        .should eq({"cancelled", "customer changed their mind", "cancel", false, nil, true})
      {step_status("cut", "approval"), step_status("cut", "second"), step_status("cut", "hold")}.should eq({"cancelled", "cancelled", "waiting"})
      detail = WfSpec.get("/api/v1/workflows/cut")
      detail["status"].as_s.should eq("running")
      detail["steps_done"].as_i.should eq(2) # a cancelled step counts as finished
      types = WfSpec.get("/api/v1/workflows/cut/history")["items"].as_a.map { |event| event["type"].as_s }
      types.should contain("scope_started")
      types.count("step_cancelled").should eq(2)
      types.index!("scope_cancel_requested").should be < types.index!("scope_cancelled")
    end

    it "is audited with the scope and the reason, masked, and stores the masked reason in the history" do
      WfSpec.start("scoped", id: "audited")
      WfSpec.decide

      cancel_scope("audited", "review", {reason: "retry with password=hunter2 and token: abc123"}).status.should eq(204)

      row = WfSpec.audit.find! { |entry| entry.first == "workflow.scope_cancel" }
      {row[1], row[3]}.should eq({"audited review", "success"})
      row[2].to_s.should contain("[redacted]")
      row.to_s.should_not contain("hunter2")
      row.to_s.should_not contain("abc123")
      event = WfSpec.get("/api/v1/workflows/audited/history")["items"].as_a.find! { |item| item["type"] == "scope_cancel_requested" }
      event["data"]["reason"].as_s.should contain("[redacted]")
      event.to_s.should_not contain("hunter2")
      scope_of("audited", "review")["cancel_reason"].as_s.should_not contain("hunter2")
    end

    it "cuts a long reason, strips control characters, and uses a plain one when none is given" do
      WfSpec.start("scoped", id: "long")
      WfSpec.start("scoped", id: "bare")

      cancel_scope("long", "review", {reason: "abc\nforged " + "x" * 2000}).status.should eq(204)
      cancel_scope("bare", "review").status.should eq(204)

      reason = scope_of("long", "review")["cancel_reason"].as_s
      reason.size.should eq(500)
      reason.should_not contain("\n")
      scope_of("bare", "review")["cancel_reason"].as_s.should eq("scope cancelled")
      WfSpec.audit.find! { |entry| entry.first == "workflow.scope_cancel" && entry[1] == "long review" }[2].to_s.size.should be < 220
    end

    it "cancels a scope that has not started, so its steps never run" do
      WfSpec.start("scoped", id: "early")

      cancel_scope("early", "review").status.should eq(204)
      3.times { WfSpec.decide }

      {scope_of("early", "review")["status"].as_s, step_status("early", "approval")}.should eq({"cancelled", "cancelled"})
    end

    it "answers 409 when there is nothing left to cancel: asked twice, finished, or the run is over" do
      WfSpec.start("scoped", id: "twice")
      WfSpec.start("scoped", id: "over")
      WfSpec.post("/api/v1/workflows/over/terminate")

      first = cancel_scope("twice", "review")
      again = cancel_scope("twice", "review")
      3.times { WfSpec.decide }
      later = cancel_scope("twice", "review")
      closed = cancel_scope("over", "review")

      {first.status, again.status, later.status, closed.status}.should eq({204, 409, 409, 409})
      again["error"]["code"].as_s.should eq("conflict")
    end

    it "refuses a shielded scope with scope_not_cancellable, and an unknown scope or run" do
      WfSpec.start("scoped", id: "shield")
      WfSpec.start(id: "no-scopes")

      shielded = cancel_scope("shield", "tidy")
      unknown = cancel_scope("shield", "nope")
      plain = cancel_scope("no-scopes", "review")
      ghost = cancel_scope("ghost", "review")

      {shielded.status, shielded["error"]["code"].as_s}.should eq({422, "scope_not_cancellable"})
      {unknown.status, plain.status, ghost.status}.should eq({404, 404, 404})
      scope_of("shield", "tidy")["status"].as_s.should_not eq("cancelling")
      WfSpec.audit.count { |entry| entry.first == "workflow.scope_cancel" && entry.last == "failure" }.should eq(4)
    end

    it "needs the operator role" do
      WfSpec.start("scoped", id: "viewed")

      viewer = cancel_scope("viewed", "review", nil, WfSpec.signed_in(JoobQUI::Api::Role::Viewer))

      viewer.status.should eq(403)
      scope_of("viewed", "review")["status"].as_s.should eq("not_started")
    end
  end

  describe "the rest of the workflow API with scopes" do
    it "lets a bulk cancel and a single cancel act on a run that has scopes, and keeps listing them" do
      WfSpec.start("scoped", id: "bulk-1")
      WfSpec.decide

      bulk = WfSpec.post("/api/v1/workflows/bulk", {action: "cancel", ids: ["bulk-1"], reason: "tidy up"})

      bulk.status.should eq(200)
      {bulk["succeeded"].as_i, bulk["conflicted"].as_a.size, bulk["failed"].as_a.size}.should eq({1, 0, 0})
      detail = WfSpec.get("/api/v1/workflows/bulk-1")
      detail["cancel_requested"].as_bool.should be_true
      detail["scopes"].as_a.size.should eq(2)
    end

    it "folds the scope events into time travel data: they come through the history, masked like any event" do
      WfSpec.start("scoped", id: "travel")
      WfSpec.decide
      cancel_scope("travel", "review", {reason: "api_key=sk-live-123"})
      3.times { WfSpec.decide }

      history = WfSpec.get("/api/v1/workflows/travel/history")["items"].as_a

      history.select { |event| event["type"] == "step_cancelled" }.map { |event| {event["step_id"].as_s, event["data"]["scope_id"].as_s} }.sort!.should eq([{"approval", "review"}, {"second", "review"}])
      history.to_s.should_not contain("sk-live-123")
      history.find! { |event| event["type"] == "scope_cancelled" }["data"]["scope_id"].as_s.should eq("review")
    end
  end
end
