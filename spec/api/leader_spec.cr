require "./access_support"

describe "leaders in the API" do
  it "reports each role's lease on /metrics, 1 for the one this instance holds" do
    collector = JoobQUI::Api::Metrics::Collector.new(->(_limit : Int32) { [] of JoobQUI::Api::Views::Queue }, -> { {} of String => Int64 },
      -> { {} of String => Array(Int64) }, -> { 0 }, -> { {} of String => Int64 }, JoobQUI::Api::Metrics::Requests.new, {} of String => String,
      leaders: -> { {"alerts" => true, "retention" => false} })

    text = collector.render
    text.should contain("# TYPE joobqui_leader gauge\n")
    text.should contain(%(joobqui_leader{role="alerts"} 1\n))
    text.should contain(%(joobqui_leader{role="retention"} 0\n))
  end

  it "reports no leader samples when this process runs no leaders" do
    collector = JoobQUI::Api::Metrics::Collector.new(->(_limit : Int32) { [] of JoobQUI::Api::Views::Queue }, -> { {} of String => Int64 },
      -> { {} of String => Array(Int64) }, -> { 0 }, -> { {} of String => Int64 }, JoobQUI::Api::Metrics::Requests.new, {} of String => String,
      leaders: -> { {} of String => Bool })
    collector.render.should_not contain("joobqui_leader{")
  end

  it "purges the audit log only while this instance leads" do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset # a fresh audit log: another example may have left the shared one failing
    old = (Time.utc - 400.days).to_unix_ms
    AccessSpec.audit.write(JoobQUI::Api::AuditEvent.new(0_i64, old, "a", "admin", "x", "old.thing", "", nil, "success", "r"))

    AccessSpec.api.purge_audit_as_leader(365.days, -> { false }).should be_nil
    AccessSpec.audit.events.map(&.action).should eq(["old.thing"])

    AccessSpec.api.purge_audit_as_leader(365.days, -> { true }).should eq(1)
    AccessSpec.audit.events.map(&.action).should eq(["audit.purge"])
  end
end
