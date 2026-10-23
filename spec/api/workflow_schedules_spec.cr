require "./workflow_support"

private SCHEDULES = "/api/v1/workflow-schedules"

private def create(id : String = "nightly", admin : Bool = true, **fields) : ApiSpec::Reply
  body = {id: id, workflow: "ledger", interval_ms: 60_000}.merge(fields)
  WfSpec.post(SCHEDULES, body, admin ? WfSpec::ADMIN : WfSpec::OPERATOR)
end

private def engine_schedules : JoobQPro::Workflows::Schedules
  JoobQPro::Workflows::Schedules.new(WfSpec.engine)
end

# Fires what is due at `at` (unix ms) as the scheduler of a worker would: one scheduler per example, as one process has.
private def fire(at : Int64) : Int32
  WfSpec.scheduler.tick(at)
end

describe "workflow schedules API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    WfSpec.reset_scheduler
    WfSpec.register(WfSpec.ledger)
  end

  describe "creating" do
    it "creates an interval schedule and answers it with its next runs, the input masked" do
      reply = create(input: {kind: "daily", api_token: "tok-live-1"}, note: "Nightly close")

      reply.status.should eq(201)
      schedule = reply.json
      schedule["id"].as_s.should eq("nightly")
      schedule["workflow"].as_s.should eq("ledger")
      schedule["status"].as_s.should eq("active")
      schedule["interval_ms"].as_i.should eq(60_000)
      schedule["cron"].raw.should be_nil
      schedule["overlap"].as_s.should eq("skip")
      schedule["timezone"].as_s.should eq("UTC")
      schedule["input"]["kind"].as_s.should eq("daily")
      schedule["input"]["api_token"].as_s.should eq("[redacted]")
      schedule["note"].as_s.should eq("Nightly close")
      upcoming = schedule["upcoming"].as_a.map(&.as_i64)
      upcoming.size.should eq(5)
      upcoming.first.should eq(schedule["next_run"].as_i64)
      upcoming.each_cons(2) { |pair| (pair[1] - pair[0]).should eq(60_000) }
      %w[runs skipped missed].each { |key| schedule[key].as_i.should eq(0) }
      {schedule["last_run"].raw, schedule["last_workflow_id"].raw, schedule["last_outcome"].raw, schedule["running_workflow_id"].raw, schedule["buffered"].raw}.should eq({nil, nil, nil, nil, nil})
      schedule["completed"].as_bool.should be_false
    end

    it "creates a cron schedule in a time zone, and a paused one without upcoming runs" do
      cron = create("weekdays", interval_ms: nil, cron: "30 2 * * mon-fri", timezone: "America/New_York", overlap: "buffer_one", search_attributes: {} of String => String)
      paused = create("later", paused: true)

      cron.status.should eq(201)
      cron["cron"].as_s.should eq("30 2 * * mon-fri")
      cron["interval_ms"].raw.should be_nil
      cron["overlap"].as_s.should eq("buffer_one")
      cron["upcoming"].as_a.map { |ms| Time.unix_ms(ms.as_i64).in(Time::Location.load("America/New_York")) }.each do |time|
        {time.hour, time.minute}.should eq({2, 30})
        time.day_of_week.value.in?(1..5).should be_true
      end
      paused["status"].as_s.should eq("paused")
      paused["upcoming"].as_a.should be_empty
      paused["next_run"].raw.should be_nil
    end

    it "is for admins: an operator and a viewer are refused, and nothing is created" do
      denied = create(admin: false)
      viewer = WfSpec.post(SCHEDULES, {id: "x", workflow: "ledger", interval_ms: 60_000}, WfSpec.signed_in(JoobQUI::Api::Role::Viewer))

      {denied.status, viewer.status}.should eq({403, 403})
      denied["error"]["code"].as_s.should eq("forbidden_role")
      WfSpec.get(SCHEDULES)["items"].as_a.should be_empty
    end

    it "refuses a bad definition with a reason, a taken id with 409, and a workflow nobody registered" do
      {
        {create("bad id!"), 422},
        {create(interval_ms: nil), 422},
        {create(cron: "* * * * *"), 422},
        {create(interval_ms: nil, cron: "61 * * * *"), 422},
        {create(interval_ms: nil, cron: "* * * * *", timezone: "Mars/Olympus"), 422},
        {create(interval_ms: 10), 422},
        {create(overlap: "sometimes"), 422},
        {create(max_runs: 0), 422},
        {create(jitter_ms: -1), 422},
        {create(start_at: 2_000, end_at: 1_000), 422},
        {create(start_at: "someday"), 422},
        {create(search_attributes: {ghost: "x"}), 422},
        {create(search_attributes: ["a"]), 422},
        {create(unexpected: 1), 422},
        {create(workflow: "ghost"), 422},
        {WfSpec.post(SCHEDULES, {workflow: "ledger", interval_ms: 60_000}, WfSpec::ADMIN), 422},
      }.each_with_index { |(reply, status), index| {index, reply.status}.should eq({index, status}) }
      create.status.should eq(201)
      taken = create
      taken.status.should eq(409)
      taken["error"]["code"].as_s.should eq("conflict")
      WfSpec.get(SCHEDULES)["items"].as_a.size.should eq(1)
    end

    it "is audited with its id, workflow and timing, and the input stays out" do
      create("nightly", input: {note: "private-input-value"}, interval_ms: nil, cron: "0 3 * * *")

      WfSpec.audit.should eq([{"workflow_schedule.create", "nightly", "ledger cron 0 3 * * * UTC", "success"}])
    end
  end

  describe "reading" do
    it "lists in creation order with a cursor, and shows one by id" do
      %w[a b c].each { |id| create(id) }

      first = WfSpec.get("#{SCHEDULES}?limit=2")
      second = WfSpec.get("#{SCHEDULES}?limit=2&cursor=#{first["next_cursor"].as_s}")

      first["items"].as_a.map { |item| item["id"].as_s }.should eq(["a", "b"])
      second["items"].as_a.map { |item| item["id"].as_s }.should eq(["c"])
      second["next_cursor"].raw.should be_nil
      WfSpec.get("#{SCHEDULES}/b")["id"].as_s.should eq("b")
      WfSpec.get("#{SCHEDULES}/ghost").status.should eq(404)
      WfSpec.get(SCHEDULES, WfSpec.signed_in(JoobQUI::Api::Role::Viewer)).status.should eq(200)
    end

    it "does not lose rows or end the list early when a schedule vanishes while the page is read" do
      %w[a b c].each { |id| create(id) }
      WfSpec.engine.redis.hdel(engine_schedules.cfg_key, "b") # listed in the index, gone from the config

      first = WfSpec.get("#{SCHEDULES}?limit=2")

      first["items"].as_a.map { |item| item["id"].as_s }.should eq(["a", "c"]) # the gap is filled from the next ids
      first["next_cursor"].raw.should be_nil
    end

    it "is separate from the JoobQ schedules" do
      create

      WfSpec.get("/api/v1/schedules")["items"].as_a.map { |item| item["id"].as_s }.should_not contain("nightly")
    end
  end

  describe "changing" do
    it "keeps the fields it is not given, and changes timing from now" do
      create(jitter_ms: 5000, note: "keep me")

      reply = WfSpec.send("PUT", "#{SCHEDULES}/nightly", {interval_ms: 120_000, overlap: "allow_all"}, WfSpec::ADMIN)

      reply.status.should eq(200)
      reply["interval_ms"].as_i.should eq(120_000)
      reply["overlap"].as_s.should eq("allow_all")
      reply["jitter_ms"].as_i.should eq(5000)
      reply["note"].as_s.should eq("keep me")
      reply["upcoming"].as_a.map(&.as_i64).each_cons(2) { |pair| (pair[1] - pair[0]).should eq(120_000) }
    end

    it "switches from an interval to a cron when the old one is cleared, and clears an optional field with null" do
      create(max_runs: 5, note: "x")

      both = WfSpec.send("PUT", "#{SCHEDULES}/nightly", {cron: "0 * * * *"}, WfSpec::ADMIN)
      switched = WfSpec.send("PUT", "#{SCHEDULES}/nightly", {cron: "0 * * * *", interval_ms: nil, max_runs: nil, note: nil}, WfSpec::ADMIN)

      both.status.should eq(422)
      switched.status.should eq(200)
      {switched["cron"].as_s, switched["interval_ms"].raw, switched["max_runs"].raw, switched["note"].raw}.should eq({"0 * * * *", nil, nil, nil})
    end

    it "refuses an unknown schedule, an empty or unknown field, a workflow nobody registered, and anyone below admin" do
      create

      WfSpec.send("PUT", "#{SCHEDULES}/ghost", {jitter_ms: 1}, WfSpec::ADMIN).status.should eq(404)
      WfSpec.send("PUT", "#{SCHEDULES}/nightly", ({} of String => String), WfSpec::ADMIN).status.should eq(422)
      WfSpec.send("PUT", "#{SCHEDULES}/nightly", {color: "red"}, WfSpec::ADMIN).status.should eq(422)
      WfSpec.send("PUT", "#{SCHEDULES}/nightly", {workflow: "ghost"}, WfSpec::ADMIN).status.should eq(422)
      WfSpec.send("PUT", "#{SCHEDULES}/nightly", {jitter_ms: "a lot"}, WfSpec::ADMIN).status.should eq(422)
      WfSpec.send("PUT", "#{SCHEDULES}/nightly", {jitter_ms: 1}).status.should eq(403)
      WfSpec.get("#{SCHEDULES}/nightly")["jitter_ms"].as_i.should eq(0)
    end

    it "audits the names of the fields, not their values" do
      create(input: {a: 1})
      WfSpec.send("PUT", "#{SCHEDULES}/nightly", {input: {secret_thing: "private-input-value"}, jitter_ms: 10}, WfSpec::ADMIN)

      rows = WfSpec.audit.select { |row| row.first == "workflow_schedule.update" }
      rows.should eq([{"workflow_schedule.update", "nightly", "fields input, jitter_ms", "success"}])
    end

    it "deletes, leaving the runs it started, and is for admins" do
      create

      WfSpec.send("DELETE", "#{SCHEDULES}/nightly", nil, WfSpec::OPERATOR).status.should eq(403)
      WfSpec.send("DELETE", "#{SCHEDULES}/nightly", nil, WfSpec::ADMIN).status.should eq(204)
      WfSpec.send("DELETE", "#{SCHEDULES}/nightly", nil, WfSpec::ADMIN).status.should eq(404)
      WfSpec.get(SCHEDULES)["items"].as_a.should be_empty
      WfSpec.audit.map(&.last).should eq(["success", "denied", "success", "failure"]) # the create, then the refused, done and unknown deletes
      WfSpec.audit.last(2).map(&.first).should eq(["workflow_schedule.delete", "workflow_schedule.delete"])
    end
  end

  describe "pausing and resuming" do
    it "is for operators, idempotent, and stops and restores the upcoming runs" do
      create

      paused = WfSpec.post("#{SCHEDULES}/nightly/pause")
      again = WfSpec.post("#{SCHEDULES}/nightly/pause")
      resumed = WfSpec.post("#{SCHEDULES}/nightly/resume")

      {paused.status, again.status, resumed.status}.should eq({200, 200, 200})
      paused["status"].as_s.should eq("paused")
      paused["upcoming"].as_a.should be_empty
      resumed["status"].as_s.should eq("active")
      resumed["upcoming"].as_a.size.should eq(5)
      WfSpec.post("#{SCHEDULES}/ghost/pause").status.should eq(404)
      WfSpec.post("#{SCHEDULES}/nightly/pause", nil, WfSpec.signed_in(JoobQUI::Api::Role::Viewer)).status.should eq(403)
      done = WfSpec.audit.select { |row| row.last == "success" }.map(&.first)
      done.should eq(["workflow_schedule.create", "workflow_schedule.pause", "workflow_schedule.pause", "workflow_schedule.resume"])
      WfSpec.audit.count { |row| row.last == "denied" }.should eq(1)
    end

    it "does not fire while paused" do
      create
      WfSpec.post("#{SCHEDULES}/nightly/pause")

      fire(Time.utc.to_unix_ms + 600_000)

      WfSpec.get("#{SCHEDULES}/nightly")["runs"].as_i.should eq(0)
    end
  end

  describe "firing" do
    it "starts the run of a due fire time once, with its origin and attributes, and counts it" do
      created = create
      due = created["next_run"].as_i64

      fire(due + 1_000)
      fire(due + 1_000) # a second scheduler pass finds nothing left to start

      schedule = WfSpec.get("#{SCHEDULES}/nightly")
      schedule["runs"].as_i.should eq(1)
      schedule["last_outcome"].as_s.should eq("started")
      schedule["last_run"].as_i64.should eq(due)
      schedule["last_workflow_id"].as_s.should eq("sched-nightly-#{due}")
      schedule["running_workflow_id"].as_s.should eq("sched-nightly-#{due}")
      run = WfSpec.get("/api/v1/workflows/sched-nightly-#{due}")
      run["schedule"]["schedule_id"].as_s.should eq("nightly")
      run["schedule"]["scheduled_at"].as_i64.should eq(due)
      run["schedule"]["trigger"].as_s.should eq("schedule")
      run["attributes"]["schedule_id"].as_s.should eq("nightly")
      found = WfSpec.get("/api/v1/workflows?eq=schedule_id:nightly")
      found["items"].as_a.map { |item| item["id"].as_s }.should eq(["sched-nightly-#{due}"])
      found["matched"].as_i.should eq(1)
    end

    it "skips a fire time while the previous run is open, and says so" do
      created = create
      due = created["next_run"].as_i64
      fire(due + 1_000)

      fire(due + 61_000)

      schedule = WfSpec.get("#{SCHEDULES}/nightly")
      {schedule["runs"].as_i, schedule["skipped"].as_i, schedule["last_outcome"].as_s}.should eq({1, 1, "skipped"})
    end

    it "runs the attributes of the schedule on every run it starts" do
      WfSpec.attributes
      created = create(search_attributes: {customer: "acme"})

      fire(created["next_run"].as_i64 + 1)

      WfSpec.get("/api/v1/workflows?eq=customer:acme&eq=schedule_id:nightly")["items"].as_a.size.should eq(1)
    end
  end

  describe "triggering" do
    it "starts a run now (201), and obeys the overlap policy (200 skipped) unless it is overridden" do
      create
      due = WfSpec.get("#{SCHEDULES}/nightly")["next_run"].as_i64

      first = WfSpec.post("#{SCHEDULES}/nightly/trigger")
      second = WfSpec.post("#{SCHEDULES}/nightly/trigger")
      forced = WfSpec.post("#{SCHEDULES}/nightly/trigger", {overlap: "allow_all"})

      {first.status, second.status, forced.status}.should eq({201, 200, 201})
      first["outcome"].as_s.should eq("started")
      first["workflow_id"].as_s.should start_with("sched-nightly-manual-")
      second["outcome"].as_s.should eq("skipped")
      second["workflow_id"].raw.should be_nil
      run = WfSpec.get("/api/v1/workflows/#{first["workflow_id"].as_s}")
      run["schedule"]["trigger"].as_s.should eq("manual")
      WfSpec.get("#{SCHEDULES}/nightly")["next_run"].as_i64.should eq(due)
      WfSpec.get("#{SCHEDULES}/nightly")["last_outcome"].as_s.should eq("triggered")
    end

    it "refuses an unknown schedule, a bad overlap and a viewer, and is audited" do
      create

      WfSpec.post("#{SCHEDULES}/ghost/trigger").status.should eq(404)
      WfSpec.post("#{SCHEDULES}/nightly/trigger", {overlap: "sometimes"}).status.should eq(422)
      WfSpec.post("#{SCHEDULES}/nightly/trigger", nil, WfSpec.signed_in(JoobQUI::Api::Role::Viewer)).status.should eq(403)
      WfSpec.post("#{SCHEDULES}/nightly/trigger", nil, WfSpec::OPERATOR)
      WfSpec.audit.last.should eq({"workflow_schedule.trigger", "nightly", "started", "success"})
    end
  end

  describe "backfilling" do
    it "starts a run for each fire time in the range, and not again for a range already done" do
      from = Time.utc - 5.hours
      create(interval_ms: 3_600_000, start_at: from.to_unix_ms)
      range = {from: from.to_unix_ms, to: (from + 2.hours).to_unix_ms, overlap: "allow_all"}

      reply = WfSpec.post("#{SCHEDULES}/nightly/backfill", range)
      again = WfSpec.post("#{SCHEDULES}/nightly/backfill", range)

      reply.status.should eq(200)
      reply["count"].as_i.should eq(3)
      reply["runs"].as_a.map(&.as_s).should eq([0, 1, 2].map { |i| "sched-nightly-#{from.to_unix_ms + i * 3_600_000}" })
      {reply["existing"].as_i, reply["skipped"].as_i}.should eq({0, 0})
      reply["from"].as_i64.should eq(from.to_unix_ms)
      # the second call started nothing: it says the three runs existed, and does not count them as its own
      {again["count"].as_i, again["runs"].as_a.size, again["existing"].as_i}.should eq({0, 0, 3})
      WfSpec.get("/api/v1/workflows?eq=schedule_id:nightly")["matched"].as_i.should eq(3)
      WfSpec.get("/api/v1/workflows/#{reply["runs"][1].as_s}")["schedule"]["trigger"].as_s.should eq("backfill")
      WfSpec.get("#{SCHEDULES}/nightly")["runs"].as_i.should eq(0) # backfills do not count against max_runs
    end

    it "takes times as text, and refuses a future end, a backwards range, a long span, too many fire times and a viewer" do
      from = Time.unix((Time.utc - 5.hours).to_unix)
      create(interval_ms: 3_600_000, start_at: from.to_unix_ms)
      create("fast", interval_ms: 1_000, start_at: (Time.utc - 3.hours).to_unix_ms)

      WfSpec.post("#{SCHEDULES}/nightly/backfill", {from: from.to_rfc3339, to: (from + 1.hour).to_rfc3339, overlap: "allow_all"})["count"].as_i.should eq(2)
      {
        {"nightly", {from: from.to_unix_ms, to: (Time.utc + 1.hour).to_unix_ms}},
        {"nightly", {from: from.to_unix_ms, to: (from - 1.hour).to_unix_ms}},
        {"nightly", {from: (Time.utc - 400.days).to_unix_ms, to: Time.utc.to_unix_ms}},
        {"nightly", {from: "yesterday", to: Time.utc.to_unix_ms}},
        {"nightly", {from: from.to_unix_ms}},
        {"fast", {from: (Time.utc - 2.hours).to_unix_ms, to: Time.utc.to_unix_ms}},
        {"nightly", {from: from.to_unix_ms, to: from.to_unix_ms, overlap: "sometimes"}},
      }.each_with_index { |(id, body), index| {index, WfSpec.post("#{SCHEDULES}/#{id}/backfill", body).status}.should eq({index, 422}) }
      WfSpec.post("#{SCHEDULES}/ghost/backfill", {from: from.to_unix_ms, to: from.to_unix_ms}).status.should eq(404)
      WfSpec.post("#{SCHEDULES}/nightly/backfill", {from: from.to_unix_ms, to: from.to_unix_ms}, WfSpec.signed_in(JoobQUI::Api::Role::Viewer)).status.should eq(403)
      WfSpec.get("/api/v1/workflows?eq=schedule_id:fast")["items"].as_a.should be_empty
    end

    it "is audited with the range and how many runs it started" do
      from = Time.utc - 5.hours
      create(interval_ms: 3_600_000, start_at: from.to_unix_ms)

      WfSpec.post("#{SCHEDULES}/nightly/backfill", {from: from.to_unix_ms, to: from.to_unix_ms})

      row = WfSpec.audit.last
      {row[0], row[1], row[3]}.should eq({"workflow_schedule.backfill", "nightly", "success"})
      row[2].to_s.should end_with("1 started, 0 existed, 0 skipped")
    end

    it "starts every fire time unless told otherwise (skip leaves later ones out), and never cancels live runs" do
      from = Time.utc - 5.hours
      create(interval_ms: 3_600_000, start_at: from.to_unix_ms, overlap: "cancel_previous") # the schedule's own policy is not used
      range = {from: from.to_unix_ms, to: (from + 2.hours).to_unix_ms}

      refused = WfSpec.post("#{SCHEDULES}/nightly/backfill", range.merge({overlap: "cancel_previous"}))
      skipping = WfSpec.post("#{SCHEDULES}/nightly/backfill", range.merge({overlap: "skip"}))
      default = WfSpec.post("#{SCHEDULES}/nightly/backfill", range)

      refused.status.should eq(422)
      {skipping["count"].as_i, skipping["skipped"].as_i}.should eq({1, 2})
      {default["count"].as_i, default["existing"].as_i}.should eq({2, 1})
      WfSpec.get("/api/v1/workflows?eq=schedule_id:nightly&status=cancelled")["items"].as_a.should be_empty
    end

    it "does not count a run that was already there as started, in the answer or the audit row" do
      from = Time.utc - 5.hours
      create(interval_ms: 3_600_000, start_at: from.to_unix_ms, overlap: "allow_all")
      body = {from: from.to_unix_ms, to: (from + 1.hour).to_unix_ms}
      WfSpec.post("#{SCHEDULES}/nightly/backfill", body)

      again = WfSpec.post("#{SCHEDULES}/nightly/backfill", body)

      {again["count"].as_i, again["existing"].as_i}.should eq({0, 2})
      WfSpec.audit.last[2].to_s.should end_with("0 started, 2 existed, 0 skipped")
    end

    it "refuses a start before the retention, which would start runs it already deleted" do
      authenticator = JoobQUI::Api::Authenticators.new([JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash(ApiSpec::TOKEN)])] of JoobQUI::Api::Authenticator)
      settings = JoobQUI::Api::Retention::Settings.new(nil, 500, 1.hour, 30.days)
      server = JoobQUI::Api::Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials, JoobQUI::Api::StaticQueues.new({"default" => 1}), ApiSpec.store, retention: settings)
      server.register(WfSpec.ledger)
      start = Time.utc - 60.days
      engine_schedules.create("old", "ledger", interval_ms: 86_400_000_i64, start_at: start.to_unix_ms, overlap: JoobQPro::Workflows::OverlapPolicy::AllowAll)

      too_old = ApiSpec.post("/api/v1/workflow-schedules/old/backfill", {from: (Time.utc - 40.days).to_unix_ms, to: (Time.utc - 38.days).to_unix_ms}, on: server)
      fine = ApiSpec.post("/api/v1/workflow-schedules/old/backfill", {from: (Time.utc - 3.days).to_unix_ms, to: (Time.utc - 1.day).to_unix_ms}, on: server)

      too_old.status.should eq(422)
      too_old["error"]["message"].as_s.should contain("30 days")
      fine.status.should eq(200)
      fine["count"].as_i.should be >= 2
    end

    it "refuses to trigger or backfill a schedule that is paused or has completed" do
      from = Time.utc - 5.hours
      create(interval_ms: 3_600_000, start_at: from.to_unix_ms, paused: true)
      body = {from: from.to_unix_ms, to: from.to_unix_ms}

      paused = [WfSpec.post("#{SCHEDULES}/nightly/trigger"), WfSpec.post("#{SCHEDULES}/nightly/backfill", body)]

      paused.map(&.status).should eq([409, 409])
      paused.first["error"]["message"].as_s.should contain("paused")
      WfSpec.post("#{SCHEDULES}/nightly/resume")
      WfSpec.post("#{SCHEDULES}/nightly/backfill", body).status.should eq(200)

      create("once", interval_ms: 1_000, max_runs: 1)
      fire(Time.utc.to_unix_ms + 5_000)
      done = WfSpec.post("#{SCHEDULES}/once/trigger")
      done.status.should eq(409)
      done["error"]["message"].as_s.should contain("completed")
      WfSpec.get("/api/v1/workflows?eq=schedule_id:nightly")["items"].as_a.size.should eq(1)
    end
  end

  describe "the scheduler" do
    it "says whether any process holds the lease, and whether this server runs one" do
      before = WfSpec.get("/api/v1/workflow-scheduler")
      create
      fire(Time.utc.to_unix_ms)
      after = WfSpec.get("/api/v1/workflow-scheduler")

      before.json.as_h.should eq({"in_process" => JSON::Any.new(false), "leader_alive" => JSON::Any.new(false), "lease_ms_left" => JSON::Any.new(nil)})
      after["leader_alive"].as_bool.should be_true
      after["lease_ms_left"].as_i.should be > 0
      after["lease_ms_left"].as_i.should be <= JoobQPro::Workflows::Scheduler::LEADER_MS
      WfSpec.get("/api/v1/workflow-scheduler", WfSpec.signed_in(JoobQUI::Api::Role::Viewer)).status.should eq(200)
    end

    it "is switched on in the server by a flag" do
      authenticator = JoobQUI::Api::Authenticators.new([JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash(ApiSpec::TOKEN)])] of JoobQUI::Api::Authenticator)
      server = JoobQUI::Api::Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials, JoobQUI::Api::StaticQueues.new({"default" => 1}), ApiSpec.store, workflow_scheduler: true)

      ApiSpec.get("/api/v1/workflow-scheduler", on: server)["in_process"].as_bool.should be_true
    end

    it "fires from a fiber of the server and gives the lease up when stopped" do
      scheduler = JoobQUI::Api::WorkflowScheduler.new(engine_schedules)
      create(interval_ms: 1_000)

      scheduler.start
      scheduler.running?.should be_true
      fired = AlertSpec.wait_for(10.0) { WfSpec.get("#{SCHEDULES}/nightly")["runs"].as_i >= 1 }
      scheduler.stop

      fired.should be_true
      scheduler.running?.should be_false
      WfSpec.get("/api/v1/workflow-scheduler")["leader_alive"].as_bool.should be_false
    end
  end
end
