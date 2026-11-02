require "./access_support"

private def start(id : String, name = "smoke-test") : String
  AccessSpec.send("POST", "/api/v1/workflows", {name: name, id: id}, ApiSpec::HEADER).status.should be < 300
  id
end

private def bulk(body, headers = ApiSpec::HEADER) : ApiSpec::Reply
  AccessSpec.send("POST", "/api/v1/workflows/bulk", body, headers)
end

private def status_of(id : String) : String
  AccessSpec.get("/api/v1/workflows/#{id}", ApiSpec::HEADER)["status"].as_s
end

private def bulk_events
  AccessSpec.audit.events.select(&.action.starts_with?("workflow.bulk_"))
end

# A handler over the bulk route alone, with its own limits and a client that may not know the workflow.
private def limited(budget : Time::Span, known : Bool) : JoobQUI::Api::Handler
  store = JoobQPro::Workflows::Store.new(ApiSpec.store.redis)
  client = JoobQPro::Workflows::Client.new(store)
  client.register(JoobQUI::Workflows.smoke_test) if known
  router = ApiSpec::SpecRouter.new
  JoobQUI::Api::Resources::WorkflowBulk.new(client, store, budget, 2).routes(router.azu)
  router.handler(JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash(ApiSpec::TOKEN)]), audit: AccessSpec.audit)
end

private def through(handler : JoobQUI::Api::Handler, body) : ApiSpec::Reply
  request = HTTP::Request.new("POST", "/api/v1/workflows/bulk", HTTP::Headers{"Content-Type" => "application/json"}, body.to_json)
  ApiSpec::HEADER.each { |k, v| request.headers[k] = v }
  io = IO::Memory.new
  response = HTTP::Server::Response.new(io)
  handler.call(HTTP::Server::Context.new(request, response))
  response.close
  parsed = HTTP::Client::Response.from_io(IO::Memory.new(io.to_s))
  ApiSpec::Reply.new(parsed.status_code, parsed.headers, parsed.body)
end

describe "bulk workflow API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    AccessSpec.api.register(JoobQUI::Workflows.smoke_test)
  end

  it "terminates the named runs and reports each one's outcome" do
    a, b = start("bulk-a"), start("bulk-b")
    bulk({action: "terminate", ids: [a, "bulk-ghost"]}).json.tap do |result|
      result["succeeded"].as_i.should eq(1)
      result["missing"].as_a.map(&.as_s).should eq(["bulk-ghost"])
      result["matched"].as_i.should eq(2)
    end
    status_of(a).should eq("terminated")
    status_of(b).should eq("running")

    again = bulk({action: "terminate", ids: [a], reason: "again"}).json
    again["succeeded"].as_i.should eq(0)
    again["conflicted"][0]["id"].as_s.should eq(a)
    again["conflicted"][0]["reason"].as_s.should contain("finished")
  end

  it "cancels, signals and re-drives" do
    a, b = start("bulk-c"), start("bulk-d")
    bulk({action: "signal", ids: [a, b], signal: "go", payload: {n: 1}})["succeeded"].as_i.should eq(2)
    bulk({action: "signal", ids: [a]}).status.should eq(422)

    bulk({action: "terminate", ids: [a]})
    bulk({action: "cancel", ids: [b]})["succeeded"].as_i.should eq(1)
    bulk({action: "cancel", ids: [b, "ghost"]})["missing"].as_a.size.should eq(1)
    bulk({action: "redrive", ids: [a]})["succeeded"].as_i.should eq(1)
    AccessSpec.get("/api/v1/workflows/#{a}-redrive", ApiSpec::HEADER).status.should eq(200)

    again = bulk({action: "redrive", ids: [a]}).json
    again["succeeded"].as_i.should eq(0)
    again["conflicted"][0]["reason"].as_s.should contain("Already re-driven")
    bulk({action: "redrive", ids: [start("bulk-open")]})["conflicted"].as_a.size.should eq(1)
  end

  it "selects by filter with all_matching and a limit, and says when the limit cut the list" do
    3.times { |i| start("keep-#{i}") }
    4.times { |i| start("drop-#{i}") }

    preview = bulk({action: "terminate", all_matching: true, search: "drop", limit: 3, dry_run: true}).json
    preview["dry_run"].as_bool.should be_true
    preview["matched"].as_i.should eq(3)
    preview["truncated"].as_bool.should be_true
    preview["ids"].as_a.size.should eq(3)
    status_of("drop-0").should eq("running") # a dry run changes nothing

    done = bulk({action: "terminate", all_matching: true, status: "running", name: "smoke-test", search: "keep", limit: 500}).json
    done["succeeded"].as_i.should eq(3)
    done["truncated"].as_bool.should be_false
    (0..2).each { |i| status_of("keep-#{i}").should eq("terminated") }
    status_of("drop-1").should eq("running")
  end

  it "needs a filter and a limit with all_matching, caps both, and does not mix with ids" do
    bulk({action: "terminate", all_matching: true, limit: 10}).status.should eq(422)
    bulk({action: "terminate", all_matching: true, status: "running"}).status.should eq(422)
    bulk({action: "terminate", all_matching: true, status: "running", limit: 501}).status.should eq(422)
    bulk({action: "terminate", all_matching: true, status: "bogus", limit: 5}).status.should eq(422)
    bulk({action: "terminate", all_matching: true, status: "running", limit: 5, ids: ["x"]}).status.should eq(422)
    bulk({action: "terminate", ids: ["x"], status: "running"}).status.should eq(422)
    bulk({action: "terminate", ids: Array.new(201) { |i| "id-#{i}" }}).status.should eq(422)
    bulk({action: "terminate", ids: [] of String}).status.should eq(422)
    bulk({action: "terminate", ids: ["x"], dry_run: "yes"}).status.should eq(422)
    bulk({action: "explode", ids: ["x"]}).status.should eq(422)
    bulk({ids: ["x"]}).status.should eq(422)
    bulk({action: "terminate", ids: ["x" * 257]}).status.should eq(422)
  end

  it "dry-runs named ids: which exist, and acts on nothing" do
    a = start("bulk-e")
    result = bulk({action: "terminate", ids: [a, "nope"], dry_run: true}).json
    result["ids"].as_a.map(&.as_s).should eq([a])
    result["missing"].as_a.map(&.as_s).should eq(["nope"])
    result["succeeded"].as_i.should eq(0)
    status_of(a).should eq("running")
  end

  it "needs the operator role" do
    a = start("bulk-f")
    ApiSpec.browser.user = "v@example.com"
    ApiSpec.browser.role = JoobQUI::Api::Role::Viewer
    reply = AccessSpec.send("POST", "/api/v1/workflows/bulk", {action: "terminate", ids: [a]}, {} of String => String)

    reply.status.should eq(403)
    status_of(a).should eq("running")
  end

  it "records one audit event per call, with the count and the filter, never the ids" do
    4.times { |i| start("aud-#{i}") }
    bulk({action: "terminate", all_matching: true, search: "aud-", limit: 10})
    bulk({action: "cancel", ids: ["aud-0", "ghost"], dry_run: true})

    events = bulk_events
    events.size.should eq(2)
    events[0].action.should eq("workflow.bulk_terminate")
    events[0].target.should contain("search=\"aud-\"")
    events[0].target.should contain("limit=10")
    events[0].detail.to_s.should contain("4 matched: 4 succeeded")
    events[0].outcome.should eq("success")
    events[1].detail.to_s.should start_with("dry run: 1 matched")
    events.none? { |e| (e.target + e.detail.to_s).includes?("aud-1") }.should be_true
  end

  it "stops starting runs when the time budget is spent" do
    ids = [start("slow-a"), start("slow-b")]
    result = through(limited(0.seconds, true), {action: "terminate", ids: ids}).json

    result["succeeded"].as_i.should eq(0)
    result["unattempted"].as_a.map(&.as_s).should eq(ids)
    status_of(ids[0]).should eq("running")
  end

  it "reports a run that could not be acted on as failed, with the reason" do
    id = start("fail-a")
    bulk({action: "terminate", ids: [id]})
    # Nothing is registered under the name any more, so starting the new run fails.
    store = JoobQPro::Workflows::Store.new(ApiSpec.store.redis)
    ApiSpec.store.redis.del(store.key("def", "smoke-test", "latest"))
    result = through(limited(10.seconds, false), {action: "redrive", ids: [id]}).json

    result["succeeded"].as_i.should eq(0)
    result["failed"][0]["id"].as_s.should eq(id)
    result["failed"][0]["reason"].as_s.should contain("not registered")
  end
end
