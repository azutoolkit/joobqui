require "./support"

# Dead letters scored `days_ago` days back, on `queue`; returns their members.
private def aged(count : Int32, days_ago : Int, queue : String = "default") : Array(String)
  score = (Time.utc - days_ago.days).to_unix_ms
  members = Array.new(count) { %({"jid":"#{Random::Secure.hex(8)}","queue":"#{queue}"}) }
  JoobQ::DeadLetterQueue.add(ApiSpec.store.redis, score, members)
  members
end

private def retention(days : Int32? = 30, batch : Int32 = 500, audit : JoobQUI::Api::AuditLog = JoobQUI::Api::MemoryAuditLog.new, max_batches : Int32 = 20)
  settings = JoobQUI::Api::Retention::Settings.new(days.try(&.days), batch, 1.hour)
  JoobQUI::Api::Retention.new(ApiSpec.store.redis, audit, settings, max_batches: max_batches)
end

describe JoobQUI::Api::Retention do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
  end

  it "removes dead letters older than the retention and keeps newer ones, with the per-queue counts exact" do
    aged(3, 40, "default")
    aged(2, 40, "mailers")
    kept = aged(4, 5, "default")
    audit = JoobQUI::Api::MemoryAuditLog.new

    retention(30, audit: audit).run_once.should eq(5)

    dead = JoobQ::DeadLetterQueue.new(ApiSpec.store.redis)
    dead.count.should eq(4)
    dead.counts.should eq({"default" => 4_i64})
    ApiSpec.store.redis.zrange(JoobQ::Keys::DEAD_LETTER, 0, -1).map(&.to_s).sort!.should eq(kept.sort)
  end

  it "records one audit event with the count, and none when nothing was due" do
    aged(7, 90)
    audit = JoobQUI::Api::MemoryAuditLog.new
    task = retention(30, batch: 2, audit: audit)

    task.run_once.should eq(7)
    task.run_once.should eq(0)

    audit.events.size.should eq(1)
    event = audit.events.first
    {event.actor, event.action, event.detail, event.outcome}.should eq({"system", "dlq.retention", "7 removed", "success"})
    event.target.should eq("older than 30 days")
  end

  it "keeps everything when no retention is set" do
    aged(3, 4000)
    retention(nil).run_once.should eq(0)
    JoobQ::DeadLetterQueue.new(ApiSpec.store.redis).count.should eq(3)
  end

  it "does one bounded stretch per run: batches of the given size, at most the given number" do
    aged(10, 60)
    task = retention(30, batch: 2, max_batches: 3)

    task.run_once.should eq(6)
    JoobQ::DeadLetterQueue.new(ApiSpec.store.redis).count.should eq(4)
    task.run_once.should eq(4)
    JoobQ::DeadLetterQueue.new(ApiSpec.store.redis).counts.should be_empty
  end

  it "does not touch an entry scored exactly at the cut-off" do
    now = Time.utc
    JoobQ::DeadLetterQueue.add(ApiSpec.store.redis, (now - 30.days).to_unix_ms, [%({"jid":"edge","queue":"default"})])
    retention(30).run_once(now).should eq(0)
    JoobQ::DeadLetterQueue.new(ApiSpec.store.redis).count.should eq(1)
  end

  describe "the lease" do
    it "skips the pass while another instance holds it, and releases its own afterwards" do
      aged(3, 60)
      ApiSpec.store.redis.set(JoobQUI::Api::Retention::LEASE_KEY, "someone-else", px: 60_000)
      task = retention(30)

      task.run_once.should be_nil
      JoobQ::DeadLetterQueue.new(ApiSpec.store.redis).count.should eq(3)

      ApiSpec.store.redis.del(JoobQUI::Api::Retention::LEASE_KEY)
      task.run_once.should eq(3)
      ApiSpec.store.redis.exists(JoobQUI::Api::Retention::LEASE_KEY).should eq(0)
    end

    it "does not release a lease it no longer owns" do
      aged(1, 60)
      retention(30).run_once.should eq(1)
      # a lease someone else holds is not released by a release with another owner's token
      ApiSpec.store.redis.set(JoobQUI::Api::Retention::LEASE_KEY, "other", px: 60_000)
      ApiSpec.store.redis.eval(JoobQUI::Api::Retention::RELEASE, [JoobQUI::Api::Retention::LEASE_KEY], ["not-the-owner"])
      ApiSpec.store.redis.get(JoobQUI::Api::Retention::LEASE_KEY).should eq("other")
    end

    it "lets several instances run together without removing anything twice" do
      aged(40, 60)
      audit = JoobQUI::Api::MemoryAuditLog.new
      done = Channel(Int64?).new
      4.times { spawn { done.send(retention(30, batch: 5, audit: audit).run_once) } }
      results = Array.new(4) { done.receive }

      results.compact.sum.should eq(40)
      JoobQ::DeadLetterQueue.new(ApiSpec.store.redis).count.should eq(0)
      audit.events.sum { |e| e.detail.to_s.partition(' ').first.to_i }.should eq(40) # each pass said what it removed, nothing twice
    end
  end

  describe "settings" do
    it "reads the days: off for nothing or 0, a number from 1, and off (with a warning) for anything else" do
      JoobQUI::Api::Retention.days(nil).should be_nil
      JoobQUI::Api::Retention.days("").should be_nil
      JoobQUI::Api::Retention.days("0").should be_nil
      JoobQUI::Api::Retention.days(" 30 ").should eq(30.days)
      ["-1", "abc", "1.5", "99999999"].each { |bad| JoobQUI::Api::Retention.days(bad).should be_nil }
    end

    it "reads the batch size and interval within their limits and falls back to the defaults" do
      env = {"JOOBQUI_DLQ_RETENTION_DAYS" => "7", "JOOBQUI_RETENTION_BATCH" => "250", "JOOBQUI_RETENTION_INTERVAL_MINUTES" => "15"}
      settings = JoobQUI::Api::Retention.settings(->(name : String) { env[name]? })
      {settings.dead_letters_after, settings.batch, settings.every}.should eq({7.days, 250, 15.minutes})

      odd = {"JOOBQUI_RETENTION_BATCH" => "0", "JOOBQUI_RETENTION_INTERVAL_MINUTES" => "5000"}
      settings = JoobQUI::Api::Retention.settings(->(name : String) { odd[name]? })
      {settings.dead_letters_after, settings.batch, settings.every}.should eq({nil, 500, 60.minutes})
    end
  end

  describe "the background fiber" do
    it "runs a pass when started and stops when told to" do
      aged(3, 60)
      task = retention(30)
      task.running?.should be_false

      task.start
      task.start # a second start changes nothing
      task.running?.should be_true
      deadline = Time.instant + 5.seconds
      until JoobQ::DeadLetterQueue.new(ApiSpec.store.redis).count == 0 || Time.instant > deadline
        sleep 5.milliseconds
      end
      JoobQ::DeadLetterQueue.new(ApiSpec.store.redis).count.should eq(0)

      task.stop
      task.running?.should be_false
      task.stop # stopping twice is fine
    end

    it "does not start without a retention" do
      task = retention(nil)
      task.start
      task.running?.should be_false
    end
  end
end
