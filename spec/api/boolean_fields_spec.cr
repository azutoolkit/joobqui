require "./workflow_support"

# An explicit false is a value; only a field that is not a boolean is refused.
describe "boolean fields of workflow requests" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    WfSpec.register(WfSpec.ledger)
    WfSpec::Engine::Client.new(WfSpec.engine).builds.register("v1")
  end

  it "reads force and dry_run of a migration: absent, false, true and a non-boolean" do
    WfSpec.start(id: "mig")

    {nil, {force: false}, {dry_run: false}, {force: false, dry_run: false}, {dry_run: true}, {force: nil}}.each do |body|
      {body, WfSpec.post("/api/v1/workflows/mig/migrate", body).status}.should eq({body, 200})
    end
    [{force: "yes"}, {dry_run: "yes"}, {dry_run: 1}, {force: [true]}].each do |body|
      {body, WfSpec.post("/api/v1/workflows/mig/migrate", body).status}.should eq({body, 422})
    end
    WfSpec.post("/api/v1/workflows/mig/migrate", {force: true}).status.should eq(403) # an operator may not force
    WfSpec.post("/api/v1/workflows/mig/migrate", {force: true}, WfSpec::ADMIN).status.should eq(200)
  end

  it "reads dry_run and all_matching of a bulk call" do
    WfSpec.start(id: "bulk-a")

    {nil, false, true}.each do |value|
      WfSpec.post("/api/v1/workflows/bulk", {action: "cancel", ids: ["bulk-a"], dry_run: value}).status.should eq(200)
    end
    WfSpec.post("/api/v1/workflows/bulk", {action: "cancel", ids: ["bulk-a"], dry_run: false, all_matching: false}).status.should eq(200)
    WfSpec.post("/api/v1/workflows/bulk", {action: "cancel", ids: ["bulk-a"], dry_run: "yes"}).status.should eq(422)
    WfSpec.post("/api/v1/workflows/bulk", {action: "cancel", ids: ["bulk-a"], all_matching: "yes"}).status.should eq(422)
  end

  it "reads paused of a workflow schedule" do
    base = {workflow: "ledger", interval_ms: 60_000}
    admin = WfSpec::ADMIN

    WfSpec.post("/api/v1/workflow-schedules", base.merge({id: "s-absent"}), admin).status.should eq(201)
    WfSpec.post("/api/v1/workflow-schedules", base.merge({id: "s-false", paused: false}), admin).status.should eq(201)
    WfSpec.post("/api/v1/workflow-schedules", base.merge({id: "s-true", paused: true}), admin).status.should eq(201)
    WfSpec.post("/api/v1/workflow-schedules", base.merge({id: "s-yes", paused: "yes"}), admin).status.should eq(422)

    {"s-absent", "s-false", "s-true"}.map { |id| WfSpec.get("/api/v1/workflow-schedules/#{id}")["paused"].as_bool }.should eq({false, false, true})
    WfSpec.send("PUT", "/api/v1/workflow-schedules/s-true", {paused: false}, admin).status.should eq(200)
    WfSpec.get("/api/v1/workflow-schedules/s-true")["paused"].as_bool.should be_false
  end

  it "reads force of a build retirement and cascade of a re-pin" do
    admin = WfSpec::ADMIN
    WfSpec.start(id: "casc")
    WfSpec.post("/api/v1/workflow-builds/v1/promote", {workflow: "ledger"}, admin)

    [nil, {cascade: false}, {cascade: true}, {cascade: nil}].each do |body|
      {body, WfSpec.post("/api/v1/workflows/casc/repin", body, admin).status}.should eq({body, 200})
    end
    WfSpec.post("/api/v1/workflows/casc/repin", {cascade: "yes"}, admin).status.should eq(422)
    WfSpec.post("/api/v1/workflow-builds/v1/retire", {force: "yes"}, admin).status.should eq(422)
    WfSpec.post("/api/v1/workflow-builds/v1/retire", {force: false}, admin).status.should eq(409) # still the default of ledger: refused, not malformed
    WfSpec.post("/api/v1/workflow-builds/v1/retire", {force: true}, admin).status.should eq(409)
  end
end
