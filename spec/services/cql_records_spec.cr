require "../../src/joobqui"
require "../api/support"

# Count actual database statements on this fiber, excluding unrelated background work.
private def record_cql_statements(&) : Array(CQL::Telemetry::QueryEvent)
  events = [] of CQL::Telemetry::QueryEvent
  caller = Fiber.current
  subscriber = "record-writes-#{Random::Secure.hex(6)}"
  CQL::Telemetry.subscribe(subscriber) { |event| events << event if Fiber.current == caller }
  yield
  events
ensure
  CQL::Telemetry.unsubscribe(subscriber) if subscriber
end

describe "CQL account persistence" do
  before_each { JoobQUI.migrate! }

  it "loads both sides of the token and recovery-code relationships, including ownerless tokens" do
    tag = Random::Secure.hex(6)
    account = JoobQUI::AccountService.new.create("relations-#{tag}@example.com", "rel#{tag}", "Passw0rd!rel1")
    other = JoobQUI::AccountService.new.create("other-#{tag}@example.com", "other#{tag}", "Passw0rd!rel1")
    repo = JoobQUI::TokenRepository.new
    mine = repo.create("mine-#{tag}", Random::Secure.hex(32), JoobQUI::Api::Role::Viewer, account.email, account.id, nil)
    theirs = repo.create("theirs-#{tag}", Random::Secure.hex(32), JoobQUI::Api::Role::Viewer, other.email, other.id, nil)
    ownerless = repo.create("legacy-#{tag}", Random::Secure.hex(32), JoobQUI::Api::Role::Viewer, "legacy", nil, nil)
    mfa = JoobQUI::PgMfaStore.new
    mfa.start_setup(account.id!, "sealed")
    mfa.enable(account.id!, "sealed", 1_i64, ["hash"])

    account.tokens.all.map(&.id!).should eq([mine.id])
    account.recovery_codes.all.map(&.code_hash).should eq(["hash"])
    account.recovery_codes.all.first.account.id.should eq(account.id)
    JoobQUI::TokenRecord.find!(mine.id).account.not_nil!.id.should eq(account.id)
    JoobQUI::TokenRecord.find!(ownerless.id).account.should be_nil
    other.recovery_codes.all.should be_empty
  ensure
    {mine, theirs, ownerless}.each { |token| JoobQUI::TokenRecord.find(token.id).try(&.delete!) if token }
    account.try(&.delete!)
    other.try(&.delete!)
  end

  it "preserves security fields changed after a profile was loaded" do
    tag = Random::Secure.hex(6)
    account = JoobQUI::AccountService.new.create("stale-#{tag}@example.com", "stale#{tag}", "Passw0rd!rel1")
    JoobQUI::AccountRecord.update!(account.id!, mfa_enabled: true, mfa_secret: "sealed", mfa_last_step: 42_i64,
      oidc_issuer: "https://issuer.example", oidc_subject: tag, role_locked: true)
    account.username = "edited#{tag}"
    account.save.should be_true

    fresh = JoobQUI::AccountRecord.find!(account.id!)
    fresh.username.should eq("edited#{tag}")
    {fresh.mfa_enabled, fresh.mfa_secret, fresh.mfa_last_step}.should eq({true, "sealed", 42_i64})
    {fresh.oidc_issuer, fresh.oidc_subject, fresh.role_locked}.should eq({"https://issuer.example", tag, true})
  ensure
    account.try(&.delete!)
  end

  it "rolls back MFA state and replaced codes together when a code insert fails" do
    tag = Random::Secure.hex(6)
    account = JoobQUI::AccountService.new.create("rollback-#{tag}@example.com", "rollback#{tag}", "Passw0rd!rel1")
    mfa = JoobQUI::PgMfaStore.new
    mfa.start_setup(account.id!, "sealed")
    expect_raises(Exception) { mfa.enable(account.id!, "sealed", 1_i64, ["duplicate", "duplicate"]) }
    mfa.state(account.id!).should eq(JoobQUI::Api::Mfa::State.new(false, "sealed", nil))
    account.recovery_codes.all.should be_empty

    mfa.enable(account.id!, "sealed", 1_i64, ["original"])
    expect_raises(Exception) { mfa.replace_recovery(account.id!, ["duplicate", "duplicate"]) }
    mfa.recovery_hashes(account.id!).should eq(["original"])
  ensure
    account.try(&.delete!)
  end

  it "creates and returns a token in one database statement" do
    tag = Random::Secure.hex(6)
    token = nil.as(JoobQUI::Api::ApiToken?)
    events = record_cql_statements do
      token = JoobQUI::TokenRepository.new.create("returning-#{tag}", Random::Secure.hex(32),
        JoobQUI::Api::Role::Viewer, "legacy", nil, nil)
    end
    events.map(&.operation).should eq([:insert])
    events.first.sql.should contain("RETURNING")
    token.not_nil!.status.should eq("active")
    token.not_nil!.last_used_at.should be_nil
    JoobQUI::TokenRecord.find!(token.not_nil!.id).name.should eq("returning-#{tag}")
  ensure
    JoobQUI::TokenRecord.delete!(token.id) if token
  end

  it "inserts fifty recovery codes in one batch and claims a step with one conditional update" do
    tag = Random::Secure.hex(6)
    account = JoobQUI::AccountService.new.create("batch-#{tag}@example.com", "batch#{tag}", "Passw0rd!rel1")
    mfa = JoobQUI::PgMfaStore.new
    mfa.start_setup(account.id!, "sealed")
    hashes = Array.new(50) { |i| "hash-#{i}" }
    events = record_cql_statements { mfa.enable(account.id!, "sealed", 1_i64, hashes).should be_true }
    events.map(&.operation).should eq([:update, :delete, :insert])
    mfa.recovery_hashes(account.id!).should eq(hashes)

    events = record_cql_statements { mfa.claim_step(account.id!, 2_i64).should be_true }
    events.map(&.operation).should eq([:update])
    events = record_cql_statements { mfa.claim_step(account.id!, 2_i64).should be_false }
    events.map(&.operation).should eq([:update])

    # An empty replacement removes every old code and sends no empty INSERT.
    events = record_cql_statements { mfa.replace_recovery(account.id!, [] of String).should be_true }
    events.map(&.operation).should eq([:select, :delete])
    mfa.recovery_hashes(account.id!).should be_empty
  ensure
    account.try(&.delete!)
  end

  it "deletes only matching rows with one statement and no preliminary ID lookup" do
    tag = Random::Secure.hex(6)
    cutoff = Time.utc
    log = JoobQUI::AuditStore.new
    log.write(JoobQUI::Api::AuditEvent.new(0_i64, (cutoff - 1.day).to_unix_ms, "old", "viewer", "local", "test", "", nil, "success", tag))
    log.write(JoobQUI::Api::AuditEvent.new(0_i64, (cutoff + 1.day).to_unix_ms, "new", "viewer", "local", "test", "", nil, "success", tag))
    events = record_cql_statements do
      deleted = JoobQUI::AuditEventRecord.delete_where { |row| (row.request_id == tag) & (row.occurred_at < cutoff) }
      deleted.should eq(1)
    end
    events.map(&.operation).should eq([:delete])
    JoobQUI::AuditEventRecord.where(request_id: tag).pluck(:actor, as: String).should eq(["new"])
  ensure
    JoobQUI::AuditEventRecord.delete_by!(request_id: tag) if tag
  end

  it "reads the audit table forward from a cursor, ascending by id, and reports the newest id" do
    tag = Random::Secure.hex(6)
    {% if JoobQUI::AuditStore.has_method?(:after) && JoobQUI::AuditStore.has_method?(:newest_id) %}
      log = JoobQUI::AuditStore.new
      cursor = log.newest_id
      log.record("alice@example.com", "admin", "127.0.0.1", "token.create", "ci", outcome: "pending", request_id: tag)
      log.record("alice@example.com", "admin", "127.0.0.1", "token.create", "ci", outcome: "success", request_id: tag)
      log.record("bob@example.com", "operator", "127.0.0.1", "queue.pause", "default", outcome: "denied", request_id: tag)

      rows = log.after(cursor, 10).select { |event| event.request_id == tag }
      rows.map(&.outcome).should eq(%w[pending success denied])
      ids = rows.map(&.id)
      ids.each_cons(2) { |pair| (pair[1] > pair[0]).should be_true }
      (ids.first > cursor).should be_true

      log.after(cursor, 2).map(&.id).should eq(ids.first(2))
      log.after(ids[0], 10).select { |event| event.request_id == tag }.map(&.id).should eq(ids[1..])
      log.after(ids.last, 10).select { |event| event.request_id == tag }.should be_empty
      log.newest_id.should be >= ids.last
    {% else %}
      fail "AuditStore#after / #newest_id are not defined"
    {% end %}
  ensure
    JoobQUI::AuditEventRecord.delete_by!(request_id: tag)
  end
end
