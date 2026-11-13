require "../../src/joobqui"
require "../api/support"

private alias Notify = JoobQUI::Api::Notifications

describe JoobQUI::RedisAuditStore do
  store = JoobQUI::RedisAuditStore.new(max_entries: 5)

  before_each do
    JoobQ::RedisStore.instance.redis.del(JoobQUI::RedisAuditStore::SEQ_KEY, JoobQUI::RedisAuditStore::EVENTS_KEY)
  end

  it "writes events, assigns sequential ids, caps list size, searches by filter, and purges old entries" do
    now = Time.utc.to_unix_ms
    store.write(JoobQUI::Api::AuditEvent.new(0_i64, now - 5_000, "alice@example.com", "admin", "127.0.0.1", "queue.pause", "default", nil, "success", "req-1"))
    store.write(JoobQUI::Api::AuditEvent.new(0_i64, now - 1_000, "bob@example.com", "operator", "127.0.0.1", "workflow.cancel", "wf-1", "reason", "denied", "req-2"))

    all = store.search(JoobQUI::Api::AuditFilter.new, 0, 10)
    all.size.should eq(2)
    all.first.actor.should eq("bob@example.com")
    all.first.id.should eq(2_i64)
    all.last.id.should eq(1_i64)

    denied = store.search(JoobQUI::Api::AuditFilter.new(outcome: "denied"), 0, 10)
    denied.map(&.request_id).should eq(["req-2"])

    removed = store.purge(Time.unix_ms(now - 2_000))
    removed.should eq(1_i64)
    remaining = store.search(JoobQUI::Api::AuditFilter.new, 0, 10)
    remaining.map(&.request_id).should eq(["req-2"])
  end

  it "reads forward from a cursor, ascending by id, and reports the newest id (0 when empty)" do
    store.newest_id.should eq(0_i64)
    store.after(0_i64, 10).should eq([] of JoobQUI::Api::AuditEvent)

    store.record("alice@example.com", "admin", "127.0.0.1", "token.create", "ci", outcome: "pending", request_id: "req-1")
    store.record("alice@example.com", "admin", "127.0.0.1", "token.create", "ci", outcome: "success", request_id: "req-1")
    store.record("bob@example.com", "operator", "127.0.0.1", "queue.pause", "default", outcome: "denied", request_id: "req-2")

    store.after(0_i64, 2).map(&.id).should eq([1_i64, 2_i64])
    store.after(0_i64, 10).map(&.outcome).should eq(%w[pending success denied])
    store.after(1_i64, 10).map(&.id).should eq([2_i64, 3_i64])
    store.after(3_i64, 10).should eq([] of JoobQUI::Api::AuditEvent)
    store.newest_id.should eq(3_i64)
  end

  it "handles the boundaries: one event, no limit, a negative limit or cursor" do
    3.times { |i| store.record("alice@example.com", "admin", "127.0.0.1", "token.create", "ci", request_id: "req-#{i}") }
    store.after(0_i64, 1).map(&.id).should eq([1_i64])
    store.after(0_i64, 0).should eq([] of JoobQUI::Api::AuditEvent)
    store.after(0_i64, -1).should eq([] of JoobQUI::Api::AuditEvent)
    store.after(-5_i64, 10).map(&.id).should eq([1_i64, 2_i64, 3_i64])
  end

  it "keeps only the newest max_entries: a cursor older than the tail gets the oldest kept event" do
    7.times { |i| store.record("alice@example.com", "admin", "127.0.0.1", "token.create", "ci", request_id: "req-#{i}") }
    store.after(0_i64, 10).map(&.id).should eq([3_i64, 4_i64, 5_i64, 6_i64, 7_i64])
    store.newest_id.should eq(7_i64)
  end

  it "returns events ascending by id even when racing writers pushed them out of order" do
    redis = JoobQ::RedisStore.instance.redis
    [6_i64, 5_i64].each do |id|
      redis.lpush(JoobQUI::RedisAuditStore::EVENTS_KEY, JoobQUI::Api::AuditEvent.new(id, Time.utc.to_unix_ms, "a", "admin", "c", "x.y", "t", nil, "success", "r").to_json)
    end
    store.after(0_i64, 10).map(&.id).should eq([5_i64, 6_i64])
    store.after(5_i64, 10).map(&.id).should eq([6_i64])
    store.newest_id.should eq(6_i64)
  end

  it "reads only new events across several windows and nothing on an idle poll" do
    wide = JoobQUI::RedisAuditStore.new(max_entries: 20)
    12.times { |i| wide.record("alice@example.com", "admin", "127.0.0.1", "token.create", "ci", request_id: "req-#{i}") }
    wide.after(12_i64, 10, peek: 2, chunk: 3).should eq([] of JoobQUI::Api::AuditEvent)
    wide.after(4_i64, 10, peek: 2, chunk: 3).map(&.id).should eq((5_i64..12_i64).to_a)
    wide.after(4_i64, 3, peek: 2, chunk: 3).map(&.id).should eq([5_i64, 6_i64, 7_i64])
    wide.after(0_i64, 20, peek: 2, chunk: 3).map(&.id).should eq((1_i64..12_i64).to_a)
  end

  it "does not stop at a window shortened by an entry that is not an event" do
    wide = JoobQUI::RedisAuditStore.new(max_entries: 20)
    6.times { |i| wide.record("alice@example.com", "admin", "127.0.0.1", "token.create", "ci", request_id: "req-#{i}") }
    JoobQ::RedisStore.instance.redis.lpush(JoobQUI::RedisAuditStore::EVENTS_KEY, "not json")
    wide.after(0_i64, 20, peek: 2, chunk: 3).map(&.id).should eq((1_i64..6_i64).to_a)
  end

  it "returns each event once when a write shifts the list between two windows" do
    racing = RacingAuditStore.new(max_entries: 20)
    8.times { |i| racing.record("alice@example.com", "admin", "127.0.0.1", "token.create", "ci", request_id: "req-#{i}") }
    racing.after(0_i64, 20, peek: 2, chunk: 3).map(&.id).should eq((1_i64..8_i64).to_a)
    racing.after(0_i64, 20, peek: 2, chunk: 3).map(&.id).should eq((1_i64..9_i64).to_a)
  end
end

# Writes one event after the first window is read, as a racing writer would.
class RacingAuditStore < JoobQUI::RedisAuditStore
  @pushed = false

  protected def window(r : ::Redis::PooledClient, start : Int32, size : Int32) : Array
    raw = super
    unless @pushed
      @pushed = true
      record("bob@example.com", "admin", "127.0.0.1", "token.create", "ci", request_id: "race")
    end
    raw
  end
end

describe JoobQUI::RedisChannelStore do
  box = Notify::SecretBox.new("spec-redis-channel-key")
  store = JoobQUI::RedisChannelStore.new(box)

  before_each do
    JoobQ::RedisStore.instance.redis.del(JoobQUI::RedisChannelStore::SEQ_KEY, JoobQUI::RedisChannelStore::HASH_KEY)
  end

  it "creates, seals credentials, updates, enforces unique names, and deletes channels in Redis" do
    dest = Notify::Destination.new("ops-slack", Notify::Kind::Slack, true, JoobQPro::Alerting::AlertSeverity::Warning, nil, "https://hooks.slack.com/services/T/B/secret", "signing-secret")
    saved = store.create(dest)
    id = saved.id.not_nil!

    raw_json = JoobQ::RedisStore.instance.redis.hget(JoobQUI::RedisChannelStore::HASH_KEY, id.to_s).not_nil!
    raw_json.should_not contain("hooks.slack.com")
    raw_json.should_not contain("signing-secret")

    found = store.find(id).not_nil!
    found.name.should eq("ops-slack")
    found.url.should eq("https://hooks.slack.com/services/T/B/secret")
    found.secret.should eq("signing-secret")

    expect_raises(JoobQUI::Api::Conflict) do
      store.create(Notify::Destination.new("OPS-SLACK", Notify::Kind::Slack))
    end

    found.name = "ops-slack-renamed"
    found.secret = "rotated-secret"
    store.update(found)
    store.find(id).not_nil!.secret.should eq("rotated-secret")

    store.delete(id).should be_true
    store.find(id).should be_nil
  end

  it "reports database_configured? accurately when DATABASE_URL is omitted or blank" do
    JoobQUI.database_configured?({} of String => String).should be_false
    JoobQUI.database_configured?({"DATABASE_URL" => "   "}).should be_false
    JoobQUI.database_configured?({"DATABASE_URL" => "postgres://localhost:5432/joobqui"}).should be_true
  end
end
