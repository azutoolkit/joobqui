require "../src/joobqui"
require "../src/cli/self_hosted_cli"
require "./api/support"

# `keyspace:migrate`: how a deployment that only has the image moves a 0.7 Redis into JoobQ 0.8's `joobq:v1:` keyspace.
private def redis
  ApiSpec.store.redis
end

# What a 0.7 Redis holds for one queue: its jobs under the bare name, and the unversioned `joobq:` keys.
private def seed_old(queue : String = "ks-mail") : Nil
  job = {jid: "old-#{queue}", queue: queue, type: "T", status: "Enqueued", retries: 0, max_retries: 0}.to_json
  redis.rpush(queue, job)
  redis.zadd("joobq:delayed_jobs", Time.utc.to_unix_ms + 60_000, job)
  redis.zadd("joobq:dead_letter", Time.utc.to_unix_ms, job)
  redis.hset("joobq:stats:processed", queue, "3")
end

private def task(*args : String) : {Int32, String, String}
  stdout, stderr = IO::Memory.new, IO::Memory.new
  status = JoobQUI::Cli.run(["keyspace:migrate"] + args.to_a, stdout, stderr)
  {status, stdout.to_s, stderr.to_s}
end

# Every key of the old shapes that is still there: bare lists named in *queues*, and `joobq:` keys outside `joobq:v1:`.
private def old_keys(queues : Array(String) = ["ks-mail"]) : Array(String)
  stale = redis.keys("joobq:*").map(&.to_s).reject(&.starts_with?("#{JoobQ::Keys::PREFIX}:"))
  stale + queues.select { |name| redis.exists(name) == 1 }
end

describe "keyspace:migrate" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    JoobQUI.migrate! # the audit table; the application does this at startup
  end

  it "is a task, and a flag it does not know is refused with the usage" do
    JoobQUI::Cli.task?(["keyspace:migrate"]).should be_true
    status, _, stderr = task("--bogus")
    status.should eq(1)
    stderr.should contain("keyspace:migrate")
  end

  it "changes nothing on a dry run, and says what a run would move and which lists it would leave" do
    seed_old
    redis.rpush("ks-other", %({"jid":"x"}))
    redis.rpush("joobqui:audit:events", "kept") # the console's own list: never a queue

    status, stdout, _ = task("--dry-run", "--queue", "ks-mail")

    status.should eq(0)
    stdout.should contain("ks-mail")
    stdout.should contain(JoobQ::Keys.queue("ks-mail"))
    stdout.should contain("joobq:delayed_jobs")
    stdout.should contain("ks-other") # found, not moved unless named or --all-found
    stdout.should_not contain("joobqui:audit:events")
    redis.keys("#{JoobQ::Keys::PREFIX}:*").should be_empty
    redis.llen("ks-mail").should eq(1)
    redis.exists("joobq:delayed_jobs").should eq(1)
  end

  it "moves a 0.7 Redis to the v1 keys, leaves a list it was not told about, and is safe to run twice" do
    seed_old
    redis.rpush("ks-other", %({"jid":"x"}))

    status, stdout, stderr = task("--queue", "ks-mail")

    status.should eq(0)
    redis.llen(JoobQ::Keys.queue("ks-mail")).should eq(1)
    redis.zcard(JoobQ::Keys::DELAYED_JOBS).should eq(1)
    redis.zcard(JoobQ::Keys::DEAD_LETTER).should eq(1)
    redis.hget(JoobQ::Keys.stat("processed"), "ks-mail").should eq("3")
    old_keys.should be_empty
    JoobQ.legacy_keyspace?(["ks-mail"], ApiSpec.store).should be_false
    stdout.should contain("renamed")
    redis.llen("ks-other").should eq(1) # not named: not touched
    stderr.should contain("ks-other")

    again_status, again_out, _ = task("--queue", "ks-mail")
    again_status.should eq(0)
    again_out.should contain("Nothing to migrate")
  end

  it "moves every list it found with --all-found, and never a list of JoobQ, JoobQ Pro or this console" do
    redis.rpush("ks-a", %({"jid":"a"}))
    redis.rpush("wf_activities:ks-task", %({"jid":"b"}))
    redis.rpush("joobqui:audit:events", "kept")
    redis.rpush("joobq_pro:wf:keep", "kept")

    status, _, _ = task("--all-found")

    status.should eq(0)
    redis.llen(JoobQ::Keys.queue("ks-a")).should eq(1)
    redis.llen(JoobQ::Keys.queue("wf_activities:ks-task")).should eq(1)
    redis.exists("ks-a").should eq(0)
    redis.llen("joobqui:audit:events").should eq(1)
    redis.llen("joobq_pro:wf:keep").should eq(1)
  end

  it "refuses to run while a process holds a live heartbeat, and moves nothing" do
    seed_old
    redis.zadd(JoobQ::Keys::PROCESSING_OWNERS, Time.utc.to_unix_ms, "other-host:9")

    status, _, stderr = task("--queue", "ks-mail")

    status.should eq(1)
    stderr.should contain("other-host:9")
    redis.llen("ks-mail").should eq(1)
    redis.exists("joobq:delayed_jobs").should eq(1)
    redis.exists(JoobQ::Keys.queue("ks-mail")).should eq(0)
  end

  it "refuses a queue named like one of JoobQ's own keys" do
    redis.rpush("joobqui:audit:events", "kept")

    ["joobqui:audit:events", "joobq:delayed_jobs", "joobq_pro:wf:x"].each do |name|
      status, _, stderr = task("--queue", name)
      status.should eq(1)
      stderr.should contain("not a queue")
    end
    redis.llen("joobqui:audit:events").should eq(1)
    redis.keys("#{JoobQ::Keys::PREFIX}:*").should be_empty
  end

  it "records the move in the audit log as the command line, without a queue name or any value" do
    seed_old

    task("--queue", "ks-mail")[0].should eq(0)

    rows = JoobQUI::AuditStore.new.search(JoobQUI::Api::AuditFilter.new(action: "keyspace.migrate"), 0, 10)
    rows.map(&.outcome).should contain("success")
    rows.each { |row| row.actor.should start_with("cli:") }
    rows.each { |row| row.detail.to_s.should_not contain("ks-mail") }
  end

  it "does not audit a dry run" do
    seed_old

    rows = -> { JoobQUI::AuditStore.new.search(JoobQUI::Api::AuditFilter.new(action: "keyspace.migrate"), 0, 100).size } # the table is not flushed between examples
    before = rows.call

    task("--dry-run", "--queue", "ks-mail")[0].should eq(0)

    rows.call.should eq(before)
  end
end
