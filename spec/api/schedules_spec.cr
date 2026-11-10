require "./support"

JoobQUI::Schedules::JobTypes.register(ApiSpecJob)

# A job with a property that is left out of its JSON while nil.
class NilableSpecJob
  include JoobQ::Job

  property note : String?

  def initialize(@note = nil)
  end

  def perform
  end
end

JoobQUI::Schedules::JobTypes.register(NilableSpecJob)

private def definitions : Array(JoobQUI::Schedules::Definition)
  [
    JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Cron, "0 9 * * *", "ApiSpecJob", {"queue" => JSON::Any.new("mailers")}, nil, "America/New_York"),
    JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Interval, "every 5 minutes", "ApiSpecJob", {} of String => JSON::Any, 300_i64, "UTC"),
    JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Cron, "not a pattern", "ApiSpecJob"),
    JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Interval, "every hour", "MissingJob", {} of String => JSON::Any, 3600_i64),
  ]
end

private def build_schedule_server : JoobQUI::Api::Server
  authenticator = JoobQUI::Api::Authenticators.new([
    JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash(ApiSpec::TOKEN)]),
    JoobQUI::Api::SessionCookie.new(-> { ApiSpec.browser.user.try { |name| JoobQUI::Api::Principal.new(name, cookie: true, role: ApiSpec.browser.role) } }),
  ] of JoobQUI::Api::Authenticator)
  catalog = JoobQUI::Api::StaticQueues.new({"default" => 4, "mailers" => 2})
  JoobQUI::Api::Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials, catalog, ApiSpec.store,
    sign_up: JoobQUI::Api::SignUp::Closed, schedules: JoobQUI::Schedules::Catalog.new(-> { definitions }))
end

SCHEDULE_SERVER = build_schedule_server

private def schedule_server : JoobQUI::Api::Server
  SCHEDULE_SERVER
end

private def ids : Hash(String, String)
  definitions.map { |d| {d.expression, d.id} }.to_h
end

describe "schedules API" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "lists every schedule with its kind, zone, queue and next runs" do
    reply = ApiSpec.get("/api/v1/schedules", on: schedule_server)
    reply.status.should eq(200)
    items = reply["items"].as_a
    items.size.should eq(4)

    cron = items[0]
    cron["id"].as_s.should eq(ids["0 9 * * *"])
    cron["name"].as_s.should eq("ApiSpecJob")
    cron["kind"].as_s.should eq("cron")
    cron["expression"].as_s.should eq("0 9 * * *")
    cron["timezone"].as_s.should eq("America/New_York")
    cron["queue"].as_s.should eq("mailers")
    cron["paused"].as_bool.should be_false
    cron["last_run"].raw.should be_nil
    cron["problem"].raw.should be_nil
    runs = cron["next_runs"].as_a.map(&.as_s)
    runs.size.should eq(5)
    runs.each { |run| run.should match(/T09:00:00-0[45]:00$/) } # 09:00 in New York, whichever side of daylight saving
    runs.map { |run| Time.parse_rfc3339(run) }.each_cons(2) { |pair| pair[1].should be > pair[0] }

    interval = items[1]
    interval["kind"].as_s.should eq("interval")
    interval["queue"].as_s.should eq("default")
    interval["next_runs"].as_a.map { |run| Time.parse_rfc3339(run.as_s).to_unix % 300 }.uniq.should eq([0])
  end

  it "lists a schedule that cannot run with the reason, and no next runs" do
    items = ApiSpec.get("/api/v1/schedules", on: schedule_server)["items"].as_a
    items[2]["problem"].as_s.should start_with("Invalid cron pattern")
    items[2]["next_runs"].as_a.should be_empty
    items[3]["problem"].as_s.should contain("MissingJob")
    items[3]["queue"].raw.should be_nil
  end

  it "shows one schedule and says when it does not exist" do
    ApiSpec.get("/api/v1/schedules/#{ids["every 5 minutes"]}", on: schedule_server)["expression"].as_s.should eq("every 5 minutes")
    reply = ApiSpec.get("/api/v1/schedules/nope", on: schedule_server)
    reply.status.should eq(404)
    reply["error"]["code"].as_s.should eq("not_found")
  end

  it "pauses and resumes, remembering who paused it and keeping the pause in Redis" do
    id = ids["every 5 minutes"]
    paused = ApiSpec.post("/api/v1/schedules/#{id}/pause", on: schedule_server)
    paused.status.should eq(200)
    paused["paused"].as_bool.should be_true
    paused["paused_by"]["by"].as_s.should_not be_empty

    JoobQUI::Schedules::State.new(ApiSpec.store.redis).paused?(id).should be_true
    ApiSpec.get("/api/v1/schedules", on: schedule_server)["items"].as_a.map(&.["paused"].as_bool).should eq([false, true, false, false])

    resumed = ApiSpec.post("/api/v1/schedules/#{id}/resume", on: schedule_server)
    resumed["paused"].as_bool.should be_false
    resumed["paused_by"].raw.should be_nil
    JoobQUI::Schedules::State.new(ApiSpec.store.redis).paused?(id).should be_false
  end

  it "runs a schedule now: one job on its queue, recorded as the last run" do
    id = ids["0 9 * * *"]
    reply = ApiSpec.post("/api/v1/schedules/#{id}/run", on: schedule_server)
    reply.status.should eq(202)
    reply["queue"].as_s.should eq("mailers")
    ApiSpec.store.queue_size("mailers").should eq(1)

    last = reply["schedule"]["last_run"]
    last["job_id"].as_s.should eq(reply["job_id"].as_s)
    last["trigger"].as_s.should eq("manual")
    last["by"].as_s.should_not be_empty
  end

  it "runs a paused schedule when asked, and does not unpause it" do
    id = ids["every 5 minutes"]
    ApiSpec.post("/api/v1/schedules/#{id}/pause", on: schedule_server)
    ApiSpec.post("/api/v1/schedules/#{id}/run", on: schedule_server).status.should eq(202)
    ApiSpec.store.queue_size("default").should eq(1)
    ApiSpec.get("/api/v1/schedules/#{id}", on: schedule_server)["paused"].as_bool.should be_true
  end

  it "refuses a second run of the same schedule within the cooldown, but not another schedule" do
    id = ids["every 5 minutes"]
    ApiSpec.post("/api/v1/schedules/#{id}/run", on: schedule_server).status.should eq(202)

    again = ApiSpec.post("/api/v1/schedules/#{id}/run", on: schedule_server)
    again.status.should eq(429)
    again.headers["Retry-After"].to_i.should be_close(JoobQUI::Schedules::State::RUN_NOW_COOLDOWN, 2)
    ApiSpec.store.queue_size("default").should eq(1)

    ApiSpec.post("/api/v1/schedules/#{ids["0 9 * * *"]}/run", on: schedule_server).status.should eq(202)
  end

  it "limits how many runs one caller can start in a minute" do
    state = JoobQUI::Schedules::State.new(ApiSpec.store.redis)
    JoobQUI::Schedules::State::RUN_NOW_PER_MIN.times { |i| state.run_now_wait("schedule-#{i}", "ada").should be_nil }
    state.run_now_wait("another", "ada").should_not be_nil
    state.run_now_wait("another", "grace").should be_nil
  end

  it "does not run a schedule that cannot run" do
    reply = ApiSpec.post("/api/v1/schedules/#{ids["not a pattern"]}/run", on: schedule_server)
    reply.status.should eq(422)
    reply["error"]["message"].as_s.should contain("cannot run")
    ApiSpec.store.queue_size("default").should eq(0)
  end

  it "lets viewers look but not pause, resume or run" do
    ApiSpec.browser.user = "ada@example.com"
    ApiSpec.browser.role = JoobQUI::Api::Role::Viewer
    id = ids["every 5 minutes"]

    ApiSpec.get("/api/v1/schedules", headers: {} of String => String, on: schedule_server).status.should eq(200)
    %w[pause resume run].each do |action|
      reply = ApiSpec.post("/api/v1/schedules/#{id}/#{action}", headers: {} of String => String, on: schedule_server)
      reply.status.should eq(403)
      reply["error"]["code"].as_s.should eq("forbidden_role")
    end
    JoobQUI::Schedules::State.new(ApiSpec.store.redis).paused?(id).should be_false
  end

  it "reports schedules in capabilities" do
    ApiSpec.get("/api/v1/capabilities", on: schedule_server)["features"]["schedules"].as_bool.should be_true
  end
end

private def runner(clock : -> Time = -> { Time.utc }, waits : Array(Time::Span) = [] of Time::Span, state : JoobQUI::Schedules::State = JoobQUI::Schedules::State.new(ApiSpec.store.redis, clock)) : JoobQUI::Schedules::Runner
  JoobQUI::Schedules::Runner.new(JoobQUI::Schedules::Catalog.new(-> { definitions }), state, ApiSpec.store, clock, waits)
end

# Waits (up to a deadline) for something another fiber has to do.
private def eventually(within : Time::Span = 5.seconds, & : -> Bool) : Bool
  deadline = Time.instant + within
  until yield
    return false if Time.instant > deadline

    sleep 10.milliseconds
  end
  true
end

# A state whose run record cannot be written.
private class ForgetfulState < JoobQUI::Schedules::State
  def record_run(id : String, job_id : String, trigger : String, by : String? = nil) : Nil
    raise ::Redis::Error.new("write refused")
  end
end

describe JoobQUI::Schedules::Runner do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "enqueues one job for a tick and records it as the last run" do
    definition = definitions[1]
    tick = Time.utc(2026, 5, 1, 12, 5, 0)
    runner(-> { tick }).fire(definition, tick).should eq(JoobQUI::Schedules::Runner::Outcome::Fired)

    ApiSpec.store.queue_size("default").should eq(1)
    run = JoobQUI::Schedules::State.new(ApiSpec.store.redis).last_runs[definition.id]
    run.trigger.should eq("schedule")
    run.at.should eq(tick)
  end

  it "leaves a tick to whichever runner claimed it first" do
    definition = definitions[1]
    tick = Time.utc(2026, 5, 1, 12, 5, 0)
    runner.fire(definition, tick).should eq(JoobQUI::Schedules::Runner::Outcome::Fired)
    runner.fire(definition, tick).should eq(JoobQUI::Schedules::Runner::Outcome::Taken)
    runner.fire(definition, tick + 5.minutes).should eq(JoobQUI::Schedules::Runner::Outcome::Fired)
    ApiSpec.store.queue_size("default").should eq(2)
  end

  it "skips a paused schedule, and fires the next tick after it is resumed" do
    definition = definitions[1]
    state = JoobQUI::Schedules::State.new(ApiSpec.store.redis)
    tick = Time.utc(2026, 5, 1, 12, 5, 0)

    state.pause(definition.id, "ada")
    runner.fire(definition, tick).should eq(JoobQUI::Schedules::Runner::Outcome::Paused)
    ApiSpec.store.queue_size("default").should eq(0)
    state.last_runs.should be_empty

    state.resume(definition.id)
    runner.fire(definition, tick).should eq(JoobQUI::Schedules::Runner::Outcome::Fired) # the skipped tick was not claimed
    runner.fire(definition, tick + 5.minutes).should eq(JoobQUI::Schedules::Runner::Outcome::Fired)
    ApiSpec.store.queue_size("default").should eq(2)
  end

  it "ends the loop of a schedule that is no longer declared, and is the runner a drain stops" do
    fast = JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Interval, "every second", "ApiSpecJob", {} of String => JSON::Any, 1_i64)
    declared = [fast]
    catalog = JoobQUI::Schedules::Catalog.new(-> { declared.dup })
    running = JoobQUI::Schedules::Runner.new(catalog, JoobQUI::Schedules::State.new(ApiSpec.store.redis), ApiSpec.store)
    begin
      running.start
      JoobQUI::Schedules::Runner.running.should be(running)
      eventually { ApiSpec.store.queue_size("default") >= 1 }.should be_true

      # Registered again with another cron or payload, an SDK schedule gets a new id: the old one leaves the catalog.
      declared.clear
      catalog.refresh
      sleep 1.5.seconds # a tick already past its check may still land
      size = ApiSpec.store.queue_size("default")
      sleep 2.5.seconds
      ApiSpec.store.queue_size("default").should eq(size)
    ensure
      running.stop
    end
  end

  it "fires on its own once started, stops while paused, carries on after a resume, and stops cleanly" do
    fast = JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Interval, "every second", "ApiSpecJob", {} of String => JSON::Any, 1_i64)
    state = JoobQUI::Schedules::State.new(ApiSpec.store.redis)
    catalog = JoobQUI::Schedules::Catalog.new(-> { [fast, definitions[2]] }) # the invalid one is skipped, not fatal
    running = JoobQUI::Schedules::Runner.new(catalog, state, ApiSpec.store)
    begin
      running.start.start # a second start does not double the fibers
      eventually { ApiSpec.store.queue_size("default") >= 2 }.should be_true

      state.pause(fast.id, "ada")
      eventually { running.skipped.get >= 1 }.should be_true # a tick has now seen the pause, so none is still in flight
      paused_at = ApiSpec.store.queue_size("default")
      eventually { running.skipped.get >= 3 }.should be_true
      ApiSpec.store.queue_size("default").should eq(paused_at)

      state.resume(fast.id)
      eventually { ApiSpec.store.queue_size("default") > paused_at }.should be_true
    ensure
      running.stop
    end

    after = ApiSpec.store.queue_size("default")
    sleep 1.2.seconds # a fiber that survived stop would have fired by now
    ApiSpec.store.queue_size("default").should eq(after)
  end

  it "forgets last runs of schedules that are no longer configured when it starts" do
    state = JoobQUI::Schedules::State.new(ApiSpec.store.redis)
    state.record_run("removed-12345678", "j1", "schedule")
    state.record_run(definitions[1].id, "j2", "schedule")
    running = runner(state: state)
    begin
      running.start
      state.last_runs.keys.should eq([definitions[1].id])
    ensure
      running.stop
    end
  end

  it "reports a schedule whose job cannot be built, and gives the tick back so another worker can retry it" do
    bad = JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Interval, "every minute", "MissingJob", {} of String => JSON::Any, 60_i64)
    tick = Time.utc(2026, 5, 1, 12, 5, 0)
    runner.fire(bad, tick).should eq(JoobQUI::Schedules::Runner::Outcome::Failed)
    JoobQUI::Schedules::State.new(ApiSpec.store.redis).claim(bad.id, tick).should be_true
  end

  it "retries a failed enqueue while holding the tick, and succeeds once the job can be built" do
    late = JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Interval, "every minute", "LateJob", {} of String => JSON::Any, 60_i64)
    tick = Time.utc(2026, 5, 1, 12, 5, 0)
    spawn do
      sleep 70.milliseconds
      JoobQUI::Schedules::JobTypes.add("LateJob", ->(json : String) { ApiSpecJob.from_json(json).as(JoobQ::Job) }, ["queue"])
    end
    runner(waits: [50.milliseconds, 50.milliseconds, 50.milliseconds]).fire(late, tick).should eq(JoobQUI::Schedules::Runner::Outcome::Fired)
    ApiSpec.store.queue_size("default").should eq(1)
    JoobQUI::Schedules::State.new(ApiSpec.store.redis).claim(late.id, tick).should be_false # still claimed: it was fired
  end

  it "still counts a tick as fired when only recording the run failed" do
    definition = definitions[1]
    state = ForgetfulState.new(ApiSpec.store.redis)
    runner(state: state).fire(definition, Time.utc(2026, 5, 1, 12, 5, 0)).should eq(JoobQUI::Schedules::Runner::Outcome::Fired)
    ApiSpec.store.queue_size("default").should eq(1)
  end
end

describe JoobQUI::Schedules::State do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "does not use up a caller's budget on a run the schedule's cooldown refused" do
    state = JoobQUI::Schedules::State.new(ApiSpec.store.redis)
    state.run_now_wait("a", "ada").should be_nil
    5.times { state.run_now_wait("a", "ada").should_not be_nil } # all refused by the cooldown
    ApiSpec.store.redis.get("joobqui:schedules:run_now:caller:ada").should eq("1")
    ApiSpec.store.redis.ttl("joobqui:schedules:run_now:caller:ada").should be > 0
  end

  it "does not leave the schedule on cooldown when the caller's budget refused" do
    state = JoobQUI::Schedules::State.new(ApiSpec.store.redis)
    JoobQUI::Schedules::State::RUN_NOW_PER_MIN.times { |i| state.run_now_wait("s#{i}", "ada").should be_nil }
    state.run_now_wait("fresh", "ada").should_not be_nil
    state.run_now_wait("fresh", "grace").should be_nil
  end
end

describe JoobQUI::Api::Resources::SchedulePresenter do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "computes next runs from the clock it is given, in the schedule's zone" do
    now = Time.utc(2026, 3, 7, 15, 0, 0) # the day before New York changes to daylight saving
    state = JoobQUI::Schedules::State.new(ApiSpec.store.redis)
    presenter = JoobQUI::Api::Resources::SchedulePresenter.new(state, JoobQUI::Schedules::Catalog.new(-> { definitions }), -> { now })

    presenter.one(definitions[0]).next_runs.first(3).should eq(
      ["2026-03-08T09:00:00-04:00", "2026-03-09T09:00:00-04:00", "2026-03-10T09:00:00-04:00"])
    presenter.one(definitions[1]).next_runs.first.should eq("2026-03-07T15:05:00+00:00")
  end

  it "hides the values of secret-looking arguments at any depth" do
    args = JSON.parse(%({"queue":"mailers","API_KEY":"k","smtp_password":"p","nested":{"Authorization":"Bearer x","ok":1,"list":[{"client_secret":"s","n":2}]}})).as_h
    safe = JoobQUI::Api::Resources::SchedulePresenter.redact(args)
    safe.to_json.should eq(%({"queue":"mailers","API_KEY":"[redacted]","smtp_password":"[redacted]","nested":{"Authorization":"[redacted]","ok":1,"list":[{"client_secret":"[redacted]","n":2}]}}))
    more = JSON.parse(%({"private_key":"k","passwd":"p","Pwd":"p","auth_header":"a","bearer":"b","cookie":"c","sentry_dsn":"d","url":"postgres://user:pw@db.example.com:5432/app","plain":"https://example.com/x"})).as_h
    safe_more = JoobQUI::Api::Resources::SchedulePresenter.redact(more)
    safe_more.values.map(&.as_s).should eq(%w[[redacted] [redacted] [redacted] [redacted] [redacted] [redacted] [redacted]] + ["postgres://[redacted]@db.example.com:5432/app", "https://example.com/x"])
    args["API_KEY"].as_s.should eq("k") # the schedule itself is untouched
  end

  it "never sends a secret argument over the API" do
    secret = JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Interval, "every minute", "ApiSpecJob",
      {"password" => JSON::Any.new("hunter2")}, 60_i64)
    presenter = JoobQUI::Api::Resources::SchedulePresenter.new(JoobQUI::Schedules::State.new(ApiSpec.store.redis), JoobQUI::Schedules::Catalog.new(-> { [secret] }))
    presenter.all.to_json.should_not contain("hunter2")
  end
end

# An SDK schedule enqueues a job onto a queue any polyglot worker can claim, without the job class being compiled in.
describe "SDK (sdk_schedules) scheduling" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "reads sdk_schedules from the YAML file as SDK definitions that need no JobTypes registration" do
    file = File.tempname("sdk_sched", ".yml")
    File.write(file, <<-YAML)
      joobq:
        settings:
          default_queue: "default"
      sdk_schedules:
        - name: "nightly-report"
          every: "5 minutes"
          queue: "reports"
          job_type: "GenerateReportJob"
          payload: {kind: "daily"}
          max_retries: 2
        - name: "cron-digest"
          cron: "0 9 * * *"
          timezone: "America/New_York"
          queue: "mailers"
          job_type: "DigestJob"
      YAML
    begin
      defs = JoobQUI::Schedules::Catalog.sdk_from_file(file)
      defs.size.should eq(2)
      nightly = defs[0]
      nightly.sdk?.should be_true
      nightly.name.should eq("nightly-report")
      nightly.job_class.should eq("GenerateReportJob")
      nightly.seconds.should eq(300)
      nightly.queue.should eq("reports") # never asks JobTypes whether GenerateReportJob is registered
      nightly.problem.should be_nil
      nightly.sdk.not_nil!.max_retries.should eq(2)

      digest = defs[1]
      digest.kind.cron?.should be_true
      digest.zone_name.should eq("America/New_York")
      digest.queue.should eq("mailers")
      # The catalog does not demand an SDK queue be one of JoobQ's configured queues.
      JoobQUI::Schedules::Catalog.new(-> { defs }, -> { ["default"] }).problem(nightly).should be_nil
    ensure
      File.delete(file) if File.exists?(file)
    end
  end

  it "fires an SDK schedule into a job document any SDK worker can claim" do
    spec = JoobQUI::Schedules::Definition::SdkSpec.new(
      job_type: "GenerateReportJob", queue: "sdk-sched-q", payload: JSON.parse(%({"kind":"daily"})), max_retries: 4)
    definition = JoobQUI::Schedules::Definition.new(
      JoobQUI::Schedules::Kind::Interval, "every 5 minutes", "GenerateReportJob", {} of String => JSON::Any,
      300_i64, "UTC", 1, spec, "nightly-report")

    tick = Time.utc(2026, 5, 1, 12, 5, 0)
    runner(-> { tick }).fire(definition, tick).should eq(JoobQUI::Schedules::Runner::Outcome::Fired)
    ApiSpec.store.queue_size("sdk-sched-q").should eq(1)

    # A gateway poll claims the scheduled job with its SDK job type and payload.
    workflows = JoobQPro::Workflows::Store.new(ApiSpec.store.redis)
    gateway = JoobQUI::Api::Resources::SdkGateway.new(ApiSpec.store, workflows, JoobQPro::Workflows::Client.new(workflows))
    poll = gateway.poll_tasks(JoobQUI::Api::Endpoints::Sdk::PollTasksRequest.new(
      worker_id: "py-1", task_queues: ["sdk-sched-q"], max_tasks: 1))
    poll.tasks.size.should eq(1)
    task = poll.tasks.first
    task.name.should eq("GenerateReportJob")
    task.queue.should eq("sdk-sched-q")
    task.max_retries.should eq(4)
    task.payload["kind"].as_s.should eq("daily")
  end
end

describe JoobQUI::Schedules::Catalog do
  it "reads the schedulers section of JoobQ's configuration" do
    yaml = <<-YAML
      joobq:
        schedulers:
          - timezone: "Europe/Madrid"
            cron_jobs:
              - pattern: "0 8 * * 1-5"
                job: "ApiSpecJob"
                args: {queue: "mailers", retries: 3, max_retries: 5}
            recurring_jobs:
              - interval: "90 seconds"
                job: "ApiSpecJob"
              - interval: "90 seconds"
                job: "ApiSpecJob"
      YAML
    config = JoobQ::ConfigMapper.map_to_configure(YAML.parse(yaml))

    found = JoobQUI::Schedules::Catalog.from_scheduler_configs(config)
    found.map(&.kind.to_s).should eq(["Cron", "Interval", "Interval"])
    found[0].zone_name.should eq("Europe/Madrid")
    found[0].expression.should eq("0 8 * * 1-5")
    found[0].args.to_json.should eq(%({"queue":"mailers","retries":3,"max_retries":5}))
    found[1].expression.should eq("every 90 seconds")
    found[1].seconds.should eq(90)
    found.map(&.id).uniq.size.should eq(3) # identical entries still get their own ids
    found.each { |definition| definition.problem.should be_nil }
  end
end

describe JoobQUI::Schedules::Definition do
  it "flags arguments the job does not have, such as a misspelt retries" do
    typo = JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Interval, "every minute", "ApiSpecJob",
      {"retires" => JSON::Any.new(3_i64), "queue" => JSON::Any.new("default")}, 60_i64)
    typo.problem.should eq("Unknown argument for ApiSpecJob: retires")
    typo.problem.should be(typo.problem) # worked out once
  end

  it "accepts arguments the job leaves out of its JSON while they are nil" do
    ok = JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Interval, "every minute", "NilableSpecJob",
      {"note" => JSON::Any.new("hi")}, 60_i64)
    ok.problem.should be_nil
  end

  it "flags arguments that do not fit the job, and ones the job fills in itself" do
    bad = JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Interval, "every minute", "ApiSpecJob",
      {"retries" => JSON::Any.new("many")}, 60_i64)
    bad.problem.should eq("Arguments do not fit ApiSpecJob (field retries)") # names the field, never echoes the value
    bad.queue.should be_nil

    pinned = JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Interval, "every minute", "ApiSpecJob",
      {"jid" => JSON::Any.new("x")}, 60_i64)
    pinned.problem.to_s.should contain("jid")
  end

  it "flags a queue that is not configured, but only when the configured queues are known" do
    aimed = JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Interval, "every minute", "ApiSpecJob",
      {"queue" => JSON::Any.new("nowhere")}, 60_i64)
    JoobQUI::Schedules::Catalog.new(-> { [aimed] }, -> { ["default"] }).problem(aimed).should eq(%(Queue "nowhere" is not one of the configured queues))
    JoobQUI::Schedules::Catalog.new(-> { [aimed] }, -> { [] of String }).problem(aimed).should be_nil
    JoobQUI::Schedules::Catalog.new(-> { [aimed] }, -> { ["nowhere"] }).problem(aimed).should be_nil
  end

  it "keeps a compiled-in schedule's id stable across the addition of SDK schedules (paused state survives upgrades)" do
    # Pinned so a change to the id-derivation formula for Crystal schedules fails here: the pause hash in Redis is
    # keyed by this id, so a new id would silently un-pause every schedule on deploy.
    definitions[0].id.should eq("apispecjob-bb5be5e4")
    definitions[0].sdk?.should be_false
  end

  it "gives the same id to the same schedule and another to an edited one" do
    a = definitions[0]
    JoobQUI::Schedules::Definition.new(a.kind, a.expression, a.job_class, a.args, a.seconds, a.zone_name).id.should eq(a.id)
    JoobQUI::Schedules::Definition.new(a.kind, "0 10 * * *", a.job_class, a.args, a.seconds, a.zone_name).id.should_not eq(a.id)
    a.id.should match(/^apispecjob-[0-9a-f]{8}$/)
  end

  it "describes intervals in words" do
    {1 => "every second", 90 => "every 90 seconds", 60 => "every minute", 300 => "every 5 minutes", 3600 => "every hour",
     7200 => "every 2 hours", 86400 => "every day", 11 * 86400 => "every 11 days"}.each do |seconds, text|
      JoobQUI::Schedules::Definition.interval_text(seconds.to_i64).should eq(text)
    end
  end

  it "flags an unknown time zone" do
    JoobQUI::Schedules::Definition.new(JoobQUI::Schedules::Kind::Cron, "0 9 * * *", "ApiSpecJob", {} of String => JSON::Any, nil, "Mars/Olympus")
      .problem.should eq(%(Unknown time zone "Mars/Olympus"))
  end
end
