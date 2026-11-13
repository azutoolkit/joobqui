require "./support"

private alias Audit = JoobQUI::Api

private def record_three(log : Audit::AuditLog) : Nil
  log.record("alice@example.com", "admin", "127.0.0.1", "token.create", "ci", outcome: "pending", request_id: "req-1")
  log.record("alice@example.com", "admin", "127.0.0.1", "token.create", "ci", outcome: "success", request_id: "req-1")
  log.record("bob@example.com", "operator", "127.0.0.1", "queue.pause", "default", outcome: "denied", request_id: "req-2")
end

describe JoobQUI::Api::MemoryAuditLog do
  it "gives events recorded through record strictly increasing ids" do
    log = Audit::MemoryAuditLog.new
    record_three(log)
    ids = log.events.map(&.id)
    ids.should eq(ids.sort.uniq!)
    ids.each_cons(2) { |pair| (pair[1] > pair[0]).should be_true }
  end

  it "reads forward from a cursor: ascending by id, only later events, at most limit" do
    log = Audit::MemoryAuditLog.new
    record_three(log)
    ids = log.events.map(&.id)

    log.after(0_i64, 2).map(&.id).should eq(ids.first(2))
    log.after(0_i64, 10).map(&.id).should eq(ids)
    log.after(ids[0], 10).map(&.id).should eq(ids[1..])
    log.after(ids[1], 10).map(&.request_id).should eq(["req-2"])
    log.after(ids.last, 10).should eq([] of Audit::AuditEvent)
  end

  it "handles the boundaries: one event, no limit, a negative limit or cursor" do
    log = Audit::MemoryAuditLog.new
    record_three(log)
    log.after(0_i64, 1).map(&.id).should eq([1_i64])
    log.after(0_i64, 0).should eq([] of Audit::AuditEvent)
    log.after(0_i64, -1).should eq([] of Audit::AuditEvent)
    log.after(-5_i64, 10).map(&.id).should eq([1_i64, 2_i64, 3_i64])
  end

  it "includes pending intent rows like any other row" do
    log = Audit::MemoryAuditLog.new
    record_three(log)
    log.after(0_i64, 10).map(&.outcome).should eq(%w[pending success denied])
  end

  it "reports the newest id, 0 when empty" do
    log = Audit::MemoryAuditLog.new
    log.newest_id.should eq(0_i64)
    record_three(log)
    log.newest_id.should eq(log.events.map(&.id).max)
    log.newest_id.should eq(3_i64)
  end
end

describe JoobQUI::Api::NoAuditLog do
  it "reads nothing and has no newest id" do
    log = Audit::NoAuditLog.new
    record_three(log)
    log.after(0_i64, 10).should eq([] of Audit::AuditEvent)
    log.newest_id.should eq(0_i64)
  end
end
