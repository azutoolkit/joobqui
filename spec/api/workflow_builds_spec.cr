require "./workflow_support"

private ADMIN    = WfSpec::ADMIN
private OPERATOR = WfSpec::OPERATOR

# The engine's client on the spec Redis, to register builds the way a worker does when it starts.
private def engine_client : WfSpec::Engine::Client
  WfSpec::Engine::Client.new(WfSpec.engine)
end

# One activity, so a pinned run has something to wait for.
private def charger : WfSpec::Engine::Definition
  WfSpec::Engine::Definition.new("charger", [WfSpec::Engine::Step.activity("charge", "Charge")]).validate!
end

private def promote(build : String, workflow : String = "ledger", headers = ADMIN) : ApiSpec::Reply
  WfSpec.post("/api/v1/workflow-builds/#{build}/promote", {workflow: workflow}, headers)
end

private def sets_of(reply : ApiSpec::Reply) : Array(String)
  reply["items"].as_a.map { |item| item["set"].as_s }
end

describe "worker build ids API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    WfSpec.register(WfSpec.ledger, charger)
    engine_client.builds.register("v1")
    engine_client.builds.register("v2")
  end

  describe "listing" do
    it "lists the sets with their builds, workers and backlog, the workflow's current one first" do
      engine_client.builds.register("v1.1", compatible_with: "v1")
      promote("v2").status.should eq(200)

      reply = WfSpec.get("/api/v1/workflow-builds?workflow=ledger")

      reply.status.should eq(200)
      reply["truncated"].as_bool.should be_false
      sets_of(reply).should eq(["v2", "v1"])
      engine_client.builds.register("v3")
      sets_of(WfSpec.get("/api/v1/workflow-builds?workflow=ledger")).should eq(["v2", "v3", "v1"]) # the current set, then the newest
      v2, v1 = reply["items"].as_a
      {v2["current"].as_bool, v2["default_for"].as_a.map(&.as_s), v2["builds"].as_a.map(&.as_s), v2["pinned"].as_i, v2["workers"].as_i, v2["backlog"].as_i, v2["stalled"].as_bool}
        .should eq({true, ["ledger"], ["v2"], 0, 0, 0, false})
      {v1["current"].as_bool, v1["builds"].as_a.map(&.as_s), v1["default_for"].as_a.size}.should eq({false, ["v1", "v1.1"], 0})
    end

    it "says a set is stalled when work waits for it and no worker is alive, and not once one reports in" do
      promote("v1", "charger").status.should eq(200)
      WfSpec.start("charger", id: "waits")
      WfSpec.decide

      stalled = WfSpec.get("/api/v1/workflow-builds?workflow=charger")["items"].as_a.first
      {stalled["set"].as_s, stalled["backlog"].as_i, stalled["workers"].as_i, stalled["pinned"].as_i, stalled["stalled"].as_bool}.should eq({"v1", 1, 0, 1, true})
      detail = WfSpec.get("/api/v1/workflows/waits")
      detail["build"].as_h.transform_values(&.as_s).should eq({"set" => "v1", "id" => "v1"})
      {detail["build_status"]["waiting"].as_bool, detail["build_status"]["backlog"].as_i}.should eq({true, 1})

      engine_client.builds.beat("v1", "worker-1")

      WfSpec.get("/api/v1/workflow-builds")["items"].as_a.find! { |item| item["set"] == "v1" }["stalled"].as_bool.should be_false
      WfSpec.get("/api/v1/workflows/waits")["build_status"]["waiting"].as_bool.should be_false
    end

    it "lists no sets when none exist, counts pinned runs per set and leaves out the sets without any" do
      AccessSpec.reset
      WfSpec.register(WfSpec.ledger)
      WfSpec.get("/api/v1/workflow-builds")["items"].as_a.should be_empty

      engine_client.builds.register("v1")
      engine_client.builds.register("v2")
      promote("v1").status.should eq(200)
      2.times { |index| WfSpec.start(id: "pin-#{index}") }

      pinned = WfSpec.get("/api/v1/workflow-builds/pinned")
      pinned["items"].as_a.map { |item| {item["set"].as_s, item["pinned"].as_i} }.should eq([{"v1", 2}])
    end

    it "refuses a workflow filter that is no workflow name, and limits how often a client may read the sets" do
      WfSpec.get("/api/v1/workflow-builds?workflow=bad%20name").status.should eq(422)
      WfSpec.get("/api/v1/workflow-builds?workflow=*").status.should eq(200)

      store = WfSpec.engine
      resource = JoobQUI::Api::Resources::WorkflowBuilds.new(WfSpec::Engine::Client.new(store), store,
        JoobQUI::Api::Resources::WorkflowPresenter.new(WfSpec::Engine::DefinitionCache.new(store)), JoobQUI::Api::LoginThrottle.new(limit: 2, window: 1.minute))
      router = ApiSpec::SpecRouter.new
      resource.routes(router.azu)
      call = ->(path : String) do
        action, params, _, _ = router.route("GET", path)
        context = HTTP::Server::Context.new(HTTP::Request.new("GET", path), HTTP::Server::Response.new(IO::Memory.new))
        request = JoobQUI::Api::Request.new(context, params)
        request.principal = JoobQUI::Api::Principal.new("spec", cookie: false, role: JoobQUI::Api::Role::Viewer)
        action.call(request).status
      end

      {call.call("/workflow-builds"), call.call("/workflow-builds/pinned")}.should eq({200, 200})
      expect_raises(JoobQUI::Api::TooManyRequests) { call.call("/workflow-builds") }
    end
  end

  describe "starting on a build" do
    it "pins a new run to the workflow's default, and to the build a start names" do
      promote("v2").status.should eq(200)

      WfSpec.start(id: "default-run")
      named = WfSpec.post("/api/v1/workflows", {name: "ledger", id: "named-run", build: "v1"})

      named.status.should eq(201)
      named["build"].as_h.transform_values(&.as_s).should eq({"set" => "v1", "id" => "v1"})
      WfSpec.get("/api/v1/workflows/default-run")["build"]["set"].as_s.should eq("v2")
      WfSpec.get("/api/v1/workflows?status=running")["items"].as_a.find! { |item| item["id"] == "default-run" }["build"]["id"].as_s.should eq("v2")
      events = WfSpec.get("/api/v1/workflows/named-run/history")["items"].as_a
      events.first["data"]["build_set"].as_s.should eq("v1")
    end

    it "leaves a run unpinned when nothing was promoted, and refuses a build that is not registered or malformed" do
      WfSpec.start(id: "free")

      WfSpec.get("/api/v1/workflows/free")["build"].raw.should be_nil
      WfSpec.get("/api/v1/workflows/free")["build_status"].raw.should be_nil
      WfSpec.post("/api/v1/workflows", {name: "ledger", id: "ghost-build", build: "v9"}).status.should eq(422)
      WfSpec.post("/api/v1/workflows", {name: "ledger", id: "bad-build", build: "v 1;"}).status.should eq(422)
      WfSpec.get("/api/v1/workflows/ghost-build").status.should eq(404)
    end

    it "filters the list by build id or by set, and refuses to mix the filter with attribute filters" do
      engine_client.builds.register("v1.1", compatible_with: "v1")
      WfSpec.post("/api/v1/workflows", {name: "ledger", id: "on-v1", build: "v1"})
      WfSpec.post("/api/v1/workflows", {name: "ledger", id: "on-v1-1", build: "v1.1"})
      WfSpec.post("/api/v1/workflows", {name: "ledger", id: "on-v2", build: "v2"})
      WfSpec.start(id: "unpinned")
      ids = ->(query : String) { WfSpec.get("/api/v1/workflows?#{query}")["items"].as_a.map { |item| item["id"].as_s }.sort! }

      ids.call("build=v2").should eq(["on-v2"])
      ids.call("build=v1").should eq(["on-v1", "on-v1-1"]) # v1 is also the id of the set both builds are in
      ids.call("build=v1.1").should eq(["on-v1-1"])
      ids.call("build=v9").should be_empty
      WfSpec.get("/api/v1/workflows?build=v1%20x").status.should eq(422)
      WfSpec.get("/api/v1/workflows?build=v1&eq=customer:acme").status.should eq(422)
    end

    it "answers the build query with where the run is pinned" do
      promote("v1").status.should eq(200)
      WfSpec.start(id: "q-pinned")
      engine_client.builds.beat("v1", "w")

      answer = WfSpec.post("/api/v1/workflows/q-pinned/query", {name: "build"})["result"]

      {answer["pinned"].as_bool, answer["set"].as_s, answer["build"].as_s, answer["workers"].as_i, answer["waiting"].as_bool}.should eq({true, "v1", "v1", 1, false})
      WfSpec.get("/api/v1/workflows/q-pinned")["queries"].as_a.map(&.as_s).should contain("build")
    end
  end

  describe "promote" do
    it "makes the build the default of the workflow, for every workflow with *, and is audited" do
      reply = promote("v2")

      reply.status.should eq(200)
      {reply["build"].as_s, reply["set"].as_s, reply["workflow"].as_s}.should eq({"v2", "v2", "ledger"})
      promote("v1", "*").status.should eq(200)
      WfSpec.start("charger", id: "any")
      WfSpec.get("/api/v1/workflows/any")["build"]["set"].as_s.should eq("v1")
      WfSpec.audit.select { |row| row.first == "workflow_build.promote" }.should eq([
        {"workflow_build.promote", "v2", "workflow ledger", "success"}, {"workflow_build.promote", "v1", "workflow *", "success"},
      ])
    end

    it "refuses an unknown build (404), a workflow that is not registered, a missing workflow and a malformed build (422)" do
      promote("v9").status.should eq(404)
      promote("v1", "no-such-flow").status.should eq(422)
      WfSpec.post("/api/v1/workflow-builds/v1/promote", nil, ADMIN).status.should eq(422)
      promote("v1;drop").status.should eq(422)
      # A body without a workflow is refused before the request says what it does, so that row is the generic one.
      WfSpec.audit.count { |row| row.first == "workflow_build.promote" && row.last == "failure" }.should eq(3)
    end

    it "keeps a run that is open on its build when another is promoted" do
      promote("v1").status.should eq(200)
      WfSpec.start(id: "stays")

      promote("v2").status.should eq(200)

      WfSpec.get("/api/v1/workflows/stays")["build"]["set"].as_s.should eq("v1")
    end
  end

  describe "retire" do
    it "is refused with build_in_use while it is a default or has pinned runs, and says which" do
      promote("v1").status.should eq(200)
      WfSpec.start(id: "holds")

      default = WfSpec.post("/api/v1/workflow-builds/v1/retire", nil, ADMIN)
      promote("v2").status.should eq(200)
      pinned = WfSpec.post("/api/v1/workflow-builds/v1/retire", nil, ADMIN)

      {default.status, default["error"]["code"].as_s, default["error"]["details"]["workflow"].as_s}.should eq({409, "build_in_use", "ledger"})
      {pinned.status, pinned["error"]["code"].as_s, pinned["error"]["details"]["pinned"].as_i}.should eq({409, "build_in_use", 1})
      WfSpec.get("/api/v1/workflow-builds")["items"].as_a.map { |item| item["set"].as_s }.should contain("v1")
    end

    it "retires a build nothing needs, and a build with runs when forced, which then wait to be moved" do
      engine_client.builds.register("v3")
      WfSpec.post("/api/v1/workflow-builds/v3/retire", nil, ADMIN).status.should eq(204)
      WfSpec.post("/api/v1/workflow-builds/v3/retire", nil, ADMIN).status.should eq(404) # gone for good
      promote("v1").status.should eq(200)
      WfSpec.start(id: "forced")
      promote("v2").status.should eq(200)
      WfSpec.post("/api/v1/workflow-builds/v1/retire", nil, ADMIN).status.should eq(409)

      forced = WfSpec.post("/api/v1/workflow-builds/v1/retire", {force: true}, ADMIN)

      forced.status.should eq(204)
      WfSpec.get("/api/v1/workflow-builds/pinned")["items"].as_a.map { |item| {item["set"].as_s, item["pinned"].as_i} }.should eq([{"v1", 1}])
      WfSpec.post("/api/v1/workflows", {name: "ledger", id: "late", build: "v1"}).status.should eq(422) # a retired build cannot be named any more
    end

    it "is recorded before it happens and after, with force in the detail, and refuses a malformed force" do
      WfSpec.post("/api/v1/workflow-builds/v1/retire", {force: true}, ADMIN).status.should eq(204)
      WfSpec.post("/api/v1/workflow-builds/v2/retire", {force: "yes"}, ADMIN).status.should eq(422)

      rows = WfSpec.audit.select { |row| row.first == "workflow_build.retire" }
      rows.should eq([{"workflow_build.retire", "v1", "force", "pending"}, {"workflow_build.retire", "v1", "force", "success"}])
      WfSpec.get("/api/v1/workflow-builds")["items"].as_a.map { |item| item["set"].as_s }.should eq(["v2"])
    end
  end

  describe "re-pinning one run" do
    it "moves an open run to the named build or to the workflow's default, and says when it was already there" do
      promote("v1").status.should eq(200)
      WfSpec.start(id: "mover")

      named = WfSpec.post("/api/v1/workflows/mover/repin", {build: "v2"}, ADMIN)
      again = WfSpec.post("/api/v1/workflows/mover/repin", {build: "v2"}, ADMIN)
      promote("v1").status.should eq(200)
      home = WfSpec.post("/api/v1/workflows/mover/repin", nil, ADMIN)

      {named.status, named["id"].as_s, named["moved"].as_bool, named["build"]["set"].as_s}.should eq({200, "mover", true, "v2"})
      {again["moved"].as_bool, again["build"]["set"].as_s}.should eq({false, "v2"})
      {home["moved"].as_bool, home["build"]["set"].as_s}.should eq({true, "v1"})
      WfSpec.get("/api/v1/workflows/mover/history")["items"].as_a.map { |event| event["type"].as_s }.count("build_pinned").should eq(2)
      WfSpec.audit.select { |row| row.first == "workflow.repin" }.map { |row| {row[1], row[2]} }.should eq([{"mover", "to v2"}, {"mover", "to v2"}, {"mover", "to default"}])
    end

    it "refuses a finished run (409), a run with no default to move to (409), an unknown build (422) and an unknown run (404)" do
      WfSpec.start(id: "free")
      WfSpec.start(id: "done")
      WfSpec.post("/api/v1/workflows/done/terminate")

      WfSpec.post("/api/v1/workflows/done/repin", {build: "v1"}, ADMIN).status.should eq(409)
      no_default = WfSpec.post("/api/v1/workflows/free/repin", nil, ADMIN)
      WfSpec.post("/api/v1/workflows/free/repin", {build: "v9"}, ADMIN).status.should eq(422)
      WfSpec.post("/api/v1/workflows/free/repin", {build: "v 1"}, ADMIN).status.should eq(422)
      WfSpec.post("/api/v1/workflows/ghost/repin", {build: "v1"}, ADMIN).status.should eq(404)

      {no_default.status, no_default["error"]["code"].as_s}.should eq({409, "conflict"})
    end

    it "re-sends the waiting activity to the new build's queue" do
      promote("v1", "charger").status.should eq(200)
      WfSpec.start("charger", id: "resend")
      WfSpec.decide

      WfSpec.post("/api/v1/workflows/resend/repin", {build: "v2"}, ADMIN).status.should eq(200)

      sets = WfSpec.get("/api/v1/workflow-builds")["items"].as_a.to_h { |item| {item["set"].as_s, item["backlog"].as_i} }
      sets["v2"].should eq(1)
    end

    it "limits the children a cascade follows to a few calls at once" do
      WfSpec.start(id: "cascade")
      store = WfSpec.engine
      resource = JoobQUI::Api::Resources::WorkflowBuilds.new(WfSpec::Engine::Client.new(store), store,
        JoobQUI::Api::Resources::WorkflowPresenter.new(WfSpec::Engine::DefinitionCache.new(store)), cascading: JoobQUI::Api::Resources::Gate.new(0))
      router = ApiSpec::SpecRouter.new
      resource.routes(router.azu)
      call = ->(body : String) do
        action, params, _, _ = router.route("POST", "/workflows/cascade/repin")
        context = HTTP::Server::Context.new(HTTP::Request.new("POST", "/workflows/cascade/repin", body: body), HTTP::Server::Response.new(IO::Memory.new))
        request = JoobQUI::Api::Request.new(context, params)
        request.principal = JoobQUI::Api::Principal.new("spec", cookie: false, role: JoobQUI::Api::Role::Admin)
        action.call(request).status
      end

      expect_raises(JoobQUI::Api::TooManyRequests) { call.call(%({"build":"v1","cascade":true})) }
      call.call(%({"build":"v1"})).should eq(200)
    end
  end

  describe "draining a build" do
    it "moves the pinned runs a few at a time and says how many are left" do
      promote("v1").status.should eq(200)
      3.times { |index| WfSpec.start(id: "drain-#{index}") }

      first = WfSpec.post("/api/v1/workflow-builds/v1/repin", {to: "v2", limit: 2}, ADMIN)
      second = WfSpec.post("/api/v1/workflow-builds/v1/repin", {to: "v2", limit: 2}, ADMIN)

      {first.status, first["from"].as_s, first["to"].as_s, first["moved"].as_i, first["remaining"].as_i}.should eq({200, "v1", "v2", 2, 1})
      {second["moved"].as_i, second["remaining"].as_i}.should eq({1, 0})
      WfSpec.get("/api/v1/workflow-builds/pinned")["items"].as_a.map { |item| {item["set"].as_s, item["pinned"].as_i} }.should eq([{"v2", 3}])
      WfSpec.audit.select { |row| row.first == "workflow_build.repin" }.map { |row| {row[1], row[2]} }.should eq([{"v1", "to v2, moved 2, skipped 0"}, {"v1", "to v2, moved 1, skipped 0"}])
    end

    it "sends each run to its workflow's default when no target is named, and leaves one whose workflow has none" do
      promote("v1", "ledger").status.should eq(200)
      WfSpec.start(id: "l-1")
      promote("v2", "ledger").status.should eq(200)

      moved = WfSpec.post("/api/v1/workflow-builds/v1/repin", nil, ADMIN)

      {moved["to"].raw, moved["moved"].as_i, moved["skipped"].as_i, moved["remaining"].as_i}.should eq({nil, 1, 0, 0})
      WfSpec.get("/api/v1/workflows/l-1")["build"]["set"].as_s.should eq("v2")
    end

    it "counts the runs it could not move because their workflow has no default, and does not claim they moved" do
      promote("v1", "ledger").status.should eq(200)
      WfSpec.start(id: "has-default")
      WfSpec.post("/api/v1/workflows", {name: "charger", id: "stuck", build: "v1"})
      promote("v2", "ledger").status.should eq(200)

      first = WfSpec.post("/api/v1/workflow-builds/v1/repin", nil, ADMIN)
      second = WfSpec.post("/api/v1/workflow-builds/v1/repin", nil, ADMIN)

      {first["moved"].as_i, first["skipped"].as_i, first["remaining"].as_i}.should eq({1, 1, 1})
      {second["moved"].as_i, second["skipped"].as_i, second["remaining"].as_i}.should eq({0, 1, 1})
      WfSpec.audit.select { |row| row.first == "workflow_build.repin" }.last[2].should eq("to each workflow's default, moved 0, skipped 1")
    end

    it "refuses a mistyped to, build or limit instead of reading it as the default" do
      promote("v1").status.should eq(200)
      WfSpec.start(id: "typed")

      [{to: 5}, {to: ["v2"]}, {to: ""}, {to: true}].each { |body| WfSpec.post("/api/v1/workflow-builds/v1/repin", body, ADMIN).status.should eq(422) }
      [{build: ["x"]}, {build: 5}, {build: ""}].each { |body| WfSpec.post("/api/v1/workflows/typed/repin", body, ADMIN).status.should eq(422) }
      WfSpec.post("/api/v1/workflows", {name: "ledger", id: "typed-start", build: 5}).status.should eq(422)
      WfSpec.post("/api/v1/workflows/typed/repin", {build: nil, cascade: false}, ADMIN).status.should eq(200)

      WfSpec.get("/api/v1/workflows/typed")["build"]["set"].as_s.should eq("v1")
    end

    it "refuses an unknown target, a limit out of range and a malformed build, and moves nothing" do
      promote("v1").status.should eq(200)
      WfSpec.start(id: "stay")

      [{to: "v9"}, {to: "v 2"}, {to: "v2", limit: 0}, {to: "v2", limit: 201}, {to: "v2", limit: "many"}].each do |body|
        WfSpec.post("/api/v1/workflow-builds/v1/repin", body, ADMIN).status.should eq(422)
      end
      WfSpec.post("/api/v1/workflow-builds/v1;x/repin", {to: "v2"}, ADMIN).status.should eq(422)

      WfSpec.get("/api/v1/workflows/stay")["build"]["set"].as_s.should eq("v1")
    end

    it "runs one drain at a time on a server and turns the next away with when to come back" do
      store = WfSpec.engine
      resource = JoobQUI::Api::Resources::WorkflowBuilds.new(WfSpec::Engine::Client.new(store), store,
        JoobQUI::Api::Resources::WorkflowPresenter.new(WfSpec::Engine::DefinitionCache.new(store)), draining: JoobQUI::Api::Resources::Gate.new(0))
      router = ApiSpec::SpecRouter.new
      resource.routes(router.azu)
      action, params, _, _ = router.route("POST", "/workflow-builds/v1/repin")
      context = HTTP::Server::Context.new(HTTP::Request.new("POST", "/workflow-builds/v1/repin", body: %({"to":"v2"})), HTTP::Server::Response.new(IO::Memory.new))
      request = JoobQUI::Api::Request.new(context, params)
      request.principal = JoobQUI::Api::Principal.new("spec", cookie: false, role: JoobQUI::Api::Role::Admin)

      error = expect_raises(JoobQUI::Api::TooManyRequests) { action.call(request) }

      error.retry_after.should be > 0
    end
  end

  describe "roles" do
    it "lets a viewer read the sets and an operator start on a build, and turns both away from changing where work goes" do
      viewer = WfSpec.signed_in(JoobQUI::Api::Role::Viewer)
      WfSpec.start(id: "r-1")

      WfSpec.get("/api/v1/workflow-builds", viewer).status.should eq(200)
      WfSpec.get("/api/v1/workflow-builds/pinned", viewer).status.should eq(200)
      [{"/workflow-builds/v1/promote", {workflow: "ledger"}}, {"/workflow-builds/v1/retire", nil}, {"/workflow-builds/v1/repin", {to: "v2"}},
       {"/workflows/r-1/repin", {build: "v2"}}].each do |(path, body)|
        {path, WfSpec.post("/api/v1#{path}", body, viewer).status}.should eq({path, 403})
        {path, WfSpec.post("/api/v1#{path}", body, OPERATOR).status}.should eq({path, 403})
      end
      WfSpec.post("/api/v1/workflows", {name: "ledger", id: "by-operator", build: "v1"}, OPERATOR).status.should eq(201)
      WfSpec.get("/api/v1/workflows/r-1")["build"].raw.should be_nil
    end
  end
end
