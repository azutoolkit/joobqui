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

private def task(*args) : {Int32, String, String}
  stdout, stderr = IO::Memory.new, IO::Memory.new
  status = JoobQUI::Cli.run(["keyspace:migrate"] + args.to_a, stdout, stderr)
  {status, stdout.to_s, stderr.to_s}
end

# Every key of the old shapes that is still there: bare lists named in *queues*, and `joobq:` keys outside `joobq:v1:`.
private def old_keys(queues : Array(String) = ["ks-mail"]) : Array(String)
  stale = redis.keys("joobq:*").map(&.to_s).reject(&.starts_with?("#{JoobQ::Keys::PREFIX}:"))
  stale + queues.select { |name| redis.exists(name) == 1 }
end

# A Redis that cannot take the audit row: the intent is recorded first, so the move must not start.
class JoobQUI::AuditStore
  class_property fail_writes = false

  def write(event : JoobQUI::Api::AuditEvent) : Nil
    raise "audit store down" if self.class.fail_writes
    previous_def
  end
end

# The `keyspace.migrate` rows written after *cursor* (the table is not flushed between examples), newest first.
private def audit_after(cursor : Int64) : Array(JoobQUI::Api::AuditEvent)
  JoobQUI::AuditStore.new.after(cursor, 100).select { |event| event.action == "keyspace.migrate" }.reverse
end

private def newest_audit_id : Int64
  JoobQUI::AuditStore.new.newest_id
end

describe "keyspace:migrate" do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    JoobQUI.migrate! # the audit table; the application does this at startup
    JoobQUI::AuditStore.fail_writes = false
    JoobQUI::KeyspaceMigrate.migrator = JoobQUI::KeyspaceMigrate::DEFAULT_MIGRATOR
  end

  it "is a task, and a flag it does not know is refused with the usage" do
    JoobQUI::Cli.task?(["keyspace:migrate"]).should be_true
    status, _, stderr = task("--bogus")
    status.should eq(1)
    stderr.should contain("keyspace:migrate")
  end

  it "moves and renames nothing on a dry run, and says what a run would move and which lists it would leave" do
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

    task("--queue=joobq:x")[0].should eq(1)
    ["joobqui:audit:events", "joobq:delayed_jobs", "joobq_pro:wf:x"].each do |name|
      status, _, stderr = task("--queue", name)
      status.should eq(1)
      stderr.should contain("not a queue")
    end
    redis.llen("joobqui:audit:events").should eq(1)
    redis.keys("#{JoobQ::Keys::PREFIX}:*").should be_empty
  end

  it "records the move in the audit log as the command line, a pending row then a success row, without a queue name or any value" do
    seed_old
    cursor = newest_audit_id

    task("--queue", "ks-mail")[0].should eq(0)

    rows = audit_after(cursor)
    rows.map(&.outcome).should eq(["success", "pending"])
    rows.each { |row| row.actor.should start_with("cli:") }
    rows.each { |row| row.detail.to_s.should_not contain("ks-mail") }
  end

  it "does not audit a dry run" do
    seed_old
    cursor = newest_audit_id

    task("--dry-run", "--queue", "ks-mail")[0].should eq(0)

    audit_after(cursor).should be_empty
  end

  it "moves nothing when the intent cannot be written to the audit log" do
    seed_old
    JoobQUI::AuditStore.fail_writes = true

    status, _, stderr = task("--queue", "ks-mail")

    status.should eq(1)
    stderr.should contain("audit log")
    redis.llen("ks-mail").should eq(1)
    redis.keys("#{JoobQ::Keys::PREFIX}:*").should be_empty
  end

  it "refuses a live heartbeat before any audit row is written, so a refusal records nothing" do
    seed_old
    redis.zadd(JoobQ::Keys::PROCESSING_OWNERS, Time.utc.to_unix_ms, "other-host:9")
    cursor = newest_audit_id

    task("--queue", "ks-mail")[0].should eq(1)

    audit_after(cursor).should be_empty
  end

  it "says that only JoobQ workers with a heartbeat are seen, when it refuses one" do
    seed_old
    redis.zadd(JoobQ::Keys::PROCESSING_OWNERS, Time.utc.to_unix_ms, "other-host:9")

    _, _, stderr = task("--queue", "ks-mail")

    stderr.should contain("other-host:9")
    stderr.should contain("server")
    stderr.should contain("SDK workers")
  end

  it "refuses while SDK workers hold an unexpired lease, saying until when, unless --ignore-leases says they are gone" do
    seed_old
    redis.zadd(JoobQUI::Api::Resources::SdkGateway::LEASES, Time.utc.to_unix_ms + 60_000, "token-1")
    cursor = newest_audit_id

    status, _, stderr = task("--queue", "ks-mail")

    status.should eq(1)
    stderr.should contain("--ignore-leases")
    stderr.should contain("until")
    stderr.should contain("expire")
    redis.llen("ks-mail").should eq(1)
    audit_after(cursor).should be_empty

    task("--queue", "ks-mail", "--ignore-leases")[0].should eq(0)
    redis.llen(JoobQ::Keys.queue("ks-mail")).should eq(1)
  end

  it "does not refuse for expired leases (the new server's reaper requeues them), and reports them" do
    seed_old
    redis.zadd(JoobQUI::Api::Resources::SdkGateway::LEASES, Time.utc.to_unix_ms - 60_000, "token-old")

    status, stdout, _ = task("--queue", "ks-mail")

    status.should eq(0)
    stdout.should contain("1 expired SDK lease")
    stdout.should contain("reaper")
    redis.llen(JoobQ::Keys.queue("ks-mail")).should eq(1)
  end

  it "reports leases on a dry run, open and expired apart, and writes no audit row" do
    seed_old
    redis.zadd(JoobQUI::Api::Resources::SdkGateway::LEASES, Time.utc.to_unix_ms + 60_000, "token-live")
    redis.zadd(JoobQUI::Api::Resources::SdkGateway::LEASES, Time.utc.to_unix_ms - 60_000, "token-old")
    cursor = newest_audit_id

    status, stdout, _ = task("--dry-run", "--queue", "ks-mail")

    status.should eq(0)
    stdout.should contain("1 open")
    stdout.should contain("1 expired")
    audit_after(cursor).should be_empty
  end

  it "still honours a live heartbeat when --ignore-leases is given" do
    seed_old
    redis.zadd(JoobQ::Keys::PROCESSING_OWNERS, Time.utc.to_unix_ms, "other-host:9")

    status, _, stderr = task("--queue", "ks-mail", "--ignore-leases")

    status.should eq(1)
    stderr.should contain("other-host:9")
    redis.llen("ks-mail").should eq(1)
  end

  it "leaves a key whose v1 name holds another type, names it, exits 1 and records a failure" do
    seed_old
    redis.set(JoobQ::Keys.queue("ks-mail"), "not a list")
    cursor = newest_audit_id

    status, _, stderr = task("--queue", "ks-mail")

    status.should eq(1)
    stderr.should contain("another kind of key")
    stderr.should contain(%("ks-mail"))
    redis.llen("ks-mail").should eq(1)
    redis.get(JoobQ::Keys.queue("ks-mail")).should eq("not a list")
    audit_after(cursor).map(&.outcome).should eq(["failure", "pending"])
  end

  it "merges into a v1 list that already exists, reports it as merged, and exits 0" do
    seed_old
    redis.rpush(JoobQ::Keys.queue("ks-mail"), %({"jid":"new"}))

    status, stdout, _ = task("--queue", "ks-mail")

    status.should eq(0)
    stdout.should contain("merged 1")
    redis.llen(JoobQ::Keys.queue("ks-mail")).should eq(2)
    redis.exists("ks-mail").should eq(0)
  end

  it "says it moved part of the keys when Redis fails half way, records a failure, and is safe to run again" do
    seed_old
    JoobQUI::KeyspaceMigrate.migrator = ->(names : Array(String), store : JoobQ::RedisStore) : JoobQ::Keyspace::Report {
      store.redis.renamenx("joobq:delayed_jobs", JoobQ::Keys::DELAYED_JOBS)
      raise ::Redis::Error.new("connection lost")
    }
    cursor = newest_audit_id

    status, _, stderr = task("--queue", "ks-mail")

    status.should eq(1)
    stderr.should contain("partly moved")
    stderr.should contain("run it again")
    rows = audit_after(cursor)
    rows.map(&.outcome).should eq(["failure", "pending"]) # no pending row left on its own
    rows.first.detail.to_s.should contain("interrupted")

    JoobQUI::KeyspaceMigrate.migrator = JoobQUI::KeyspaceMigrate::DEFAULT_MIGRATOR
    task("--queue", "ks-mail")[0].should eq(0)
    old_keys.should be_empty
  end

  it "records a refusal that JoobQ's own check raises after ours, moving nothing" do
    seed_old
    JoobQUI::KeyspaceMigrate.migrator = ->(names : Array(String), store : JoobQ::RedisStore) : JoobQ::Keyspace::Report {
      raise JoobQ::KeyspaceMigrationError.new("processes are live (late-host:1); stop them before migrating the keyspace")
    }
    cursor = newest_audit_id

    status, _, stderr = task("--queue", "ks-mail")

    status.should eq(1)
    stderr.should contain("late-host:1")
    rows = audit_after(cursor)
    rows.map(&.outcome).should eq(["failure", "pending"])
    rows.first.detail.to_s.should contain("refused")
    redis.llen("ks-mail").should eq(1)
  end

  it "prints a Redis error's message escaped" do
    seed_old
    JoobQUI::KeyspaceMigrate.migrator = ->(names : Array(String), store : JoobQ::RedisStore) : JoobQ::Keyspace::Report {
      raise ::Redis::Error.new("bad \e[31mnews")
    }

    _, _, stderr = task("--queue", "ks-mail")

    stderr.should_not contain('\e')
    stderr.should contain("\\e[31m")
  end

  it "takes --queue=NAME, and refuses --queue without a value, with an empty one or with another flag in its place" do
    seed_old
    task("--queue=ks-mail")[0].should eq(0)
    redis.llen(JoobQ::Keys.queue("ks-mail")).should eq(1)

    task("--queue")[0].should eq(1)
    task("--queue", "")[0].should eq(1)
    task("--queue=")[0].should eq(1)
    status, _, stderr = task("--queue", "--dry-run")
    status.should eq(1)
    stderr.should contain("--queue")
    task("--queue=--dry-run")[0].should eq(1)
  end

  it "refuses --role, which is for the account tasks, as a flag it does not know" do
    seed_old

    status, _, stderr = task("--role", "admin", "--queue", "ks-mail")

    status.should eq(1)
    stderr.should contain("keyspace:migrate")
    redis.llen("ks-mail").should eq(1)
  end

  it "moves a queue the configuration names with no flag at all" do
    JoobQ.config.queues["ks-config"] = JoobQ::Queue(ApiSpecJob).new("ks-config", 1)
    redis.rpush("ks-config", %({"jid":"c"}))

    begin
      task()[0].should eq(0)
      redis.llen(JoobQ::Keys.queue("ks-config")).should eq(1)
      redis.exists("ks-config").should eq(0)
    ensure
      JoobQ.config.queues.delete("ks-config")
    end
  end

  it "exits 1 and moves nothing when lists are left that nobody named and nothing says to leave them" do
    seed_old
    redis.rpush("ks-sdk-queue", %({"jid":"x"}))
    cursor = newest_audit_id

    status, _, stderr = task()

    status.should eq(1)
    stderr.should contain("ks-sdk-queue")
    stderr.should contain("--leave-unnamed")
    redis.exists("joobq:delayed_jobs").should eq(1) # nothing moved: no mixed state to explain
    redis.llen("ks-sdk-queue").should eq(1)
    audit_after(cursor).should be_empty
  end

  it "leaves lists nobody named, warns and exits 0 with --leave-unnamed, still moving the joobq: keys" do
    seed_old
    redis.rpush("ks-sdk-queue", %({"jid":"x"}))

    status, _, stderr = task("--leave-unnamed")

    status.should eq(0)
    stderr.should contain("ks-sdk-queue")
    redis.zcard(JoobQ::Keys::DELAYED_JOBS).should eq(1)
    redis.llen("ks-sdk-queue").should eq(1)
  end

  it "says nothing to migrate and exits 1 when only unnamed lists exist, unless they are left on purpose" do
    redis.rpush("ks-other", %({"jid":"x"}))

    task()[0].should eq(1)
    status, stdout, stderr = task("--leave-unnamed")
    status.should eq(0)
    stdout.should contain("Nothing to migrate")
    stderr.should contain("ks-other")
    redis.llen("ks-other").should eq(1)
  end

  it "prints key names escaped, so a foreign key cannot write control characters to the terminal" do
    redis.rpush("ks-\e[31mred", %({"jid":"x"}))
    redis.hset("joobq:stats:\e[31mmoved", "a", "1")
    redis.zadd(JoobQ::Keys::PROCESSING_OWNERS, Time.utc.to_unix_ms, "host\e[31m:9")

    _, stdout, stderr = task("--dry-run")
    (stdout + stderr).should_not contain('\e')
    stdout.should contain("\\e[31m")

    _, _, refused = task("--queue", "joobq:\e[1mx")
    refused.should_not contain('\e')
    _, _, running = task("--queue", "ks-mail")
    running.should_not contain('\e') # the heartbeat's owner id
  end
end
