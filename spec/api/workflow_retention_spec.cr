require "./workflow_support"

private def retention(days : Int32? = 30, batch : Int32 = 500, max_batches : Int32 = 20, audit : JoobQUI::Api::AuditLog = JoobQUI::Api::MemoryAuditLog.new)
  settings = JoobQUI::Api::Retention::Settings.new(nil, batch, 1.hour, days.try(&.days))
  JoobQUI::Api::Retention.new(ApiSpec.store.redis, audit, settings, max_batches: max_batches, prune: ->(before : Time, limit : Int32) { JoobQPro::Workflows::Client.new(WfSpec.engine).prune(before, limit) })
end

# Starts `count` runs and ends them, so they are finished runs; returns their ids.
private def finished(count : Int32, prefix : String = "old") : Array(String)
  Array.new(count) do |index|
    id = "#{prefix}-#{index}"
    WfSpec.start(id: id)
    WfSpec.post("/api/v1/workflows/#{id}/terminate").status.should eq(204)
    id
  end
end

describe "workflow retention" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    WfSpec.register(WfSpec.ledger)
  end

  describe "settings" do
    it "reads JOOBQUI_WORKFLOW_RETENTION_DAYS as whole days, and keeps everything for 0, nothing or a typo" do
      read = ->(value : String?) { JoobQUI::Api::Retention.settings(->(name : String) { name == "JOOBQUI_WORKFLOW_RETENTION_DAYS" ? value : nil }).workflows_after }

      read.call("30").should eq(30.days)
      read.call(" 7 ").should eq(7.days)
      {read.call(nil), read.call(""), read.call("0"), read.call("-3"), read.call("a week"), read.call("999999")}.should eq({nil, nil, nil, nil, nil, nil})
      JoobQUI::Api::Retention.settings(->(_name : String) { nil }).workflows_after.should be_nil
    end
  end

  describe "a pass" do
    it "deletes finished runs older than the retention with their history and indexes, and never an open run" do
      WfSpec.attributes
      WfSpec.start(id: "open", attributes: {customer: "acme"})
      WfSpec.start(id: "old-0", attributes: {customer: "acme"})
      WfSpec.post("/api/v1/workflows/old-0/terminate")
      WfSpec.start(id: "old-1")
      WfSpec.post("/api/v1/workflows/old-1/terminate")
      audit = JoobQUI::Api::MemoryAuditLog.new

      removed = retention(30, audit: audit).run_workflows_once(Time.utc + 40.days)

      removed.should eq(2)
      WfSpec.get("/api/v1/workflows/old-0").status.should eq(404)
      WfSpec.get("/api/v1/workflows/old-0/history").status.should eq(404)
      WfSpec.get("/api/v1/workflows")["items"].as_a.map { |item| item["id"].as_s }.should eq(["open"])
      WfSpec.get("/api/v1/workflows?eq=customer:acme")["items"].as_a.map { |item| item["id"].as_s }.should eq(["open"])
      WfSpec.get("/api/v1/workflows?eq=customer:acme")["matched"].as_i.should eq(1)
      audit.events.map { |event| {event.actor, event.action, event.target, event.detail, event.outcome} }.should eq([{"system", "workflow.retention", "older than 30 days", "2 removed", "success"}])
    end

    it "keeps runs that finished inside the retention" do
      finished(2)

      retention(30).run_workflows_once(Time.utc + 10.days).should eq(0)

      WfSpec.get("/api/v1/workflows")["items"].as_a.size.should eq(2)
    end

    it "deletes nothing when no retention is set, and records no audit event when nothing was due" do
      finished(2)
      audit = JoobQUI::Api::MemoryAuditLog.new

      retention(nil, audit: audit).run_workflows_once(Time.utc + 400.days).should eq(0)
      retention(30, audit: audit).run_workflows_once(Time.utc).should eq(0)

      WfSpec.get("/api/v1/workflows")["items"].as_a.size.should eq(2)
      audit.events.should be_empty
    end

    it "does a bounded stretch per pass: batches of the given size, at most the given number of them" do
      finished(7)
      task = retention(30, batch: 2, max_batches: 2)

      task.run_workflows_once(Time.utc + 40.days).should eq(4)
      task.run_workflows_once(Time.utc + 40.days).should eq(3)
      task.run_workflows_once(Time.utc + 40.days).should eq(0)
    end

    it "does nothing while another instance holds the lease" do
      finished(2)
      ApiSpec.store.redis.set(JoobQUI::Api::Retention::LEASE_KEY, "another-instance", px: 60_000)

      retention(30).run_workflows_once(Time.utc + 40.days).should be_nil

      WfSpec.get("/api/v1/workflows")["items"].as_a.size.should eq(2)
    end

    it "removes a chain whole once it has ended, and the old runs of one still open" do
      WfSpec.start(id: "chain")
      WfSpec.post("/api/v1/workflows/chain/continue-as-new")
      WfSpec.start(id: "ended")
      WfSpec.post("/api/v1/workflows/ended/continue-as-new")
      WfSpec.post("/api/v1/workflows/ended--r2/terminate")

      retention(30).run_workflows_once(Time.utc + 40.days)

      ids = WfSpec.get("/api/v1/workflows")["items"].as_a.map { |item| item["id"].as_s }
      ids.should eq(["chain--r2"]) # the open run stays, the run it moved on from is old enough, the ended chain is gone
    end

    it "keeps the run a schedule still follows, so the overlap check does not start a second chain" do
      schedules = JoobQPro::Workflows::Schedules.new(WfSpec.engine)
      scheduler = JoobQPro::Workflows::Scheduler.new(schedules)
      schedules.create("nightly", "ledger", interval_ms: 60_000_i64)
      due = schedules.describe("nightly").not_nil!.next_run.not_nil!
      scheduler.tick(due + 1_000)
      head = "sched-nightly-#{due}"
      WfSpec.post("/api/v1/workflows/#{head}/continue-as-new")

      retention(30).run_workflows_once(Time.utc + 40.days)
      scheduler.tick(due + 61_000)

      schedule = schedules.describe("nightly").not_nil!
      {schedule.runs, schedule.skipped, schedule.running_workflow_id}.should eq({1, 1, "#{head}--r2"}) # still one chain, and the second fire time met it
      WfSpec.get("/api/v1/workflows?eq=schedule_id:nightly")["matched"].as_i.should eq(1)
    end
  end

  describe "a pass that goes wrong or is cut short" do
    it "still records what it deleted when a later batch fails" do
      audit = JoobQUI::Api::MemoryAuditLog.new
      settings = JoobQUI::Api::Retention::Settings.new(nil, 2, 1.hour, 30.days)
      calls = 0
      prune = ->(_before : Time, _limit : Int32) do
        calls += 1
        raise "the store went away" if calls == 2
        2
      end
      task = JoobQUI::Api::Retention.new(ApiSpec.store.redis, audit, settings, prune: prune)

      expect_raises(Exception, "the store went away") { task.run_workflows_once(Time.utc) }

      calls.should eq(2)
      audit.events.map { |event| {event.action, event.detail} }.should eq([{"workflow.retention", "2 removed"}])
      last, total = JoobQUI::Api::Retention.workflow_pass(ApiSpec.store.redis)
      {last.not_nil!.removed, total}.should eq({2, 2})
      ApiSpec.store.redis.exists(JoobQUI::Api::Retention::LEASE_KEY).should eq(0) # and the lease was given back
    end

    it "keeps its lease alive between batches" do
      settings = JoobQUI::Api::Retention::Settings.new(nil, 1, 1.hour, 30.days)
      redis = ApiSpec.store.redis
      remaining = [] of Int64
      calls = 0
      prune = ->(_before : Time, _limit : Int32) do
        calls += 1
        remaining << redis.pttl(JoobQUI::Api::Retention::LEASE_KEY) if calls == 2
        redis.pexpire(JoobQUI::Api::Retention::LEASE_KEY, 200) if calls == 1 # a slow first batch: the lease is nearly gone
        calls < 3 ? 1 : 0
      end

      JoobQUI::Api::Retention.new(redis, JoobQUI::Api::MemoryAuditLog.new, settings, lease_for: 10.minutes, prune: prune).run_workflows_once(Time.utc)

      remaining.first.should be > 300_000 # renewed to the full lease after the first batch
    end

    it "stops between batches once the task is stopping" do
      settings = JoobQUI::Api::Retention::Settings.new(nil, 1, 1.hour, 30.days)
      calls = 0
      task = JoobQUI::Api::Retention.new(ApiSpec.store.redis, JoobQUI::Api::MemoryAuditLog.new, settings, prune: ->(_b : Time, _l : Int32) { calls += 1; 1 })

      task.stop
      task.run_workflows_once(Time.utc)

      calls.should eq(0)
    end
  end

  describe "GET /workflow-retention" do
    it "says it is off by default" do
      reply = WfSpec.get("/api/v1/workflow-retention")

      reply.status.should eq(200)
      reply["enabled"].as_bool.should be_false
      {reply["days"].raw, reply["last_run"].raw, reply["total_removed"].as_i}.should eq({nil, nil, 0})
      reply["batch"].as_i.should eq(JoobQUI::Api::Retention::DEFAULT_BATCH)
    end

    it "shows the setting and what the last pass and all passes removed, to every instance" do
      settings = JoobQUI::Api::Retention::Settings.new(nil, 100, 15.minutes, 30.days)
      authenticator = JoobQUI::Api::Authenticators.new([JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash(ApiSpec::TOKEN)])] of JoobQUI::Api::Authenticator)
      server = JoobQUI::Api::Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials, JoobQUI::Api::StaticQueues.new({"default" => 1}), ApiSpec.store, retention: settings)
      finished(3)
      task = retention(30, batch: 100)
      at = Time.utc + 40.days

      task.run_workflows_once(at)
      finished(1, "later")
      task.run_workflows_once(at + 1.minute)

      reply = ApiSpec.get("/api/v1/workflow-retention", on: server)
      reply["enabled"].as_bool.should be_true
      {reply["days"].as_i, reply["batch"].as_i, reply["interval_minutes"].as_i}.should eq({30, 100, 15})
      reply["last_run"]["removed"].as_i.should eq(1)
      reply["last_run"]["at"].as_i64.should eq((at + 1.minute).to_unix_ms)
      reply["total_removed"].as_i.should eq(4)
      ApiSpec.get("/api/v1/capabilities", on: server)["features"]["workflow_retention"].as_bool.should be_true
    end

    it "can be read by a viewer" do
      WfSpec.get("/api/v1/workflow-retention", WfSpec.signed_in(JoobQUI::Api::Role::Viewer)).status.should eq(200)
    end
  end

  describe "capabilities" do
    it "tells the console which parts of the workflow engine this server has" do
      features = WfSpec.get("/api/v1/capabilities")["features"]

      %w[search_attributes workflow_schedules workflow_versioning continue_as_new workflow_updates workflow_replay].each do |flag|
        {flag, features[flag].as_bool}.should eq({flag, true})
      end
      features["workflow_retention"].as_bool.should be_false
    end
  end
end
