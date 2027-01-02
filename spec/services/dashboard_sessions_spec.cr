require "../spec_helper"

private DETAILS = {"approval" => "a1b2", "approver" => "ana", "approver_key" => "SHA256:ana", "person_key" => "SHA256:ana", "reason" => "Queues\nlag"}

private def event(action : String, ended : String? = nil, details = DETAILS) : Azu::Instrumentation::AuditEvent
  Azu::Instrumentation::AuditEvent.new(action, ended ? "DELETE" : "POST", nil, "/session", Azu::Auth::Identity.new("ana", "ana"), 200,
    Azu::Instrumentation::AuditOutcome::Succeeded, ended, 2.seconds, "visit-1", ended ? nil : "127.0.0.1", details)
end

private def change(action : String, outcome = Azu::Instrumentation::AuditOutcome::Pending, code : String? = nil) : Azu::Instrumentation::AuditEvent
  details = DETAILS.merge({"change" => "change-1", "kind" => "tasks", "what" => "retention:run", "signed_by" => "sam", "signed_key" => "SHA256:sam"})
  Azu::Instrumentation::AuditEvent.new(action, "POST", nil, "/changes", Azu::Auth::Identity.new("ana", "ana"), 200, outcome, code, 2.seconds,
    "visit-1", nil, details)
end

private def configuration(enabled : Bool, url : String = "") : Azu::Configuration
  Azu::Configuration.new.tap do |config|
    config.env = Azu::Environment::Test
    config.remote_dashboard = Azu::Dev::Remote::Configuration.new(enabled)
    config.remote_dashboard.url = url
  end
end

private def with_addresses(public_url : String?, render : String? = nil, &)
  before = {ENV["JOOBQUI_PUBLIC_URL"]?, ENV["RENDER_EXTERNAL_URL"]?}
  ENV["JOOBQUI_PUBLIC_URL"], ENV["RENDER_EXTERNAL_URL"] = public_url, render
  yield
ensure
  before.try { |public_url, render| ENV["JOOBQUI_PUBLIC_URL"], ENV["RENDER_EXTERNAL_URL"] = public_url, render }
end

private def events(log : JoobQUI::Api::AuditLog) : Array(JoobQUI::Api::AuditEvent)
  log.search(JoobQUI::Api::AuditFilter.new, 0, 10).reverse
end

describe JoobQUI::DashboardSessions do
  it "records who looks and why, and then how it ended" do
    log = JoobQUI::Api::MemoryAuditLog.new
    sessions = JoobQUI::DashboardSessions.new(log)
    sessions.record(event("dashboard.session_start", details: DETAILS.merge({"ticket" => "OPS-7"})))
    sessions.record(event("dashboard.session_end", ended: "idle"))

    opened, closed = events(log)
    {opened.action, opened.actor, opened.client, opened.outcome, opened.request_id}.should eq({"dashboard.open", "dashboard:ana", "127.0.0.1", "success", "visit-1"})
    {opened.target, opened.detail}.should eq({"SHA256:ana, without an approval", "OPS-7: Queueslag"})
    {closed.action, closed.actor, closed.detail, closed.request_id}.should eq({"dashboard.close", "dashboard:ana", "idle", "visit-1"})
  end

  it "records who approved it where somebody has to" do
    log = JoobQUI::Api::MemoryAuditLog.new
    JoobQUI::DashboardSessions.new(log).record(event("dashboard.session_start", details: DETAILS.merge({"approver" => "sam", "approver_key" => "SHA256:sam"})))
    events(log).first.target.should eq "SHA256:ana, approved by sam with SHA256:sam"
  end

  it "records a change before it is made, with who signed it, and then how it went" do
    log = JoobQUI::Api::MemoryAuditLog.new
    sessions = JoobQUI::DashboardSessions.new(log)
    sessions.record(change("dashboard.change"))
    sessions.record(change("dashboard.change_result", Azu::Instrumentation::AuditOutcome::Failed, "timeout"))

    asked, went = events(log)
    {asked.action, asked.actor, asked.target, asked.outcome, asked.request_id}.should eq({"dashboard.change", "dashboard:ana", "retention:run", "pending", "visit-1"})
    asked.detail.should eq "tasks, signed by sam with SHA256:sam (change-1)"
    {went.action, went.target, went.outcome, went.detail}.should eq({"dashboard.change_result", "retention:run", "failure", "change-1: timeout"})
  end

  it "raises when a change cannot be recorded, so that Azu does not make it" do
    log = JoobQUI::Api::MemoryAuditLog.new
    log.fail = true
    sessions = JoobQUI::DashboardSessions.new(log)
    expect_raises(Exception, "audit store down") { sessions.record(change("dashboard.change")) }
    sessions.record(change("dashboard.change_result"))
  end

  it "ignores every other audit event of Azu" do
    log = JoobQUI::Api::MemoryAuditLog.new
    JoobQUI::DashboardSessions.new(log).record(event("queue.pause"))
    events(log).should be_empty
  end

  it "raises when the opening cannot be recorded, so that Azu lets nobody in, and lets a visit end all the same" do
    log = JoobQUI::Api::MemoryAuditLog.new
    log.fail = true
    sessions = JoobQUI::DashboardSessions.new(log)
    expect_raises(Exception, "audit store down") { sessions.record(event("dashboard.session_start")) }
    sessions.record(event("dashboard.session_end", ended: "idle"))
  end

  it "asks Azu for audit events only while the dashboard is on" do
    log = JoobQUI::Api::MemoryAuditLog.new
    off, on = configuration(false), configuration(true, "https://queues.example.com")
    JoobQUI::DashboardSessions.install(off, log)
    JoobQUI::DashboardSessions.install(on, log)

    off.emit_audit!(event("dashboard.session_start"))
    off.audit.enabled?.should be_false
    events(log).should be_empty

    on.emit_audit!(event("dashboard.session_start"))
    events(log).size.should eq 1
  end

  it "names the deployment after the public address, unless it was given another name" do
    with_addresses("https://queues.example.com/ ") do
      config = configuration(true)
      JoobQUI::DashboardSessions.install(config, JoobQUI::Api::MemoryAuditLog.new)
      {config.remote_dashboard.url, config.remote_dashboard.app_name}.should eq({"https://queues.example.com", "JoobQUI"})

      named = configuration(true, "https://staging.example.com")
      JoobQUI::DashboardSessions.install(named, JoobQUI::Api::MemoryAuditLog.new)
      named.remote_dashboard.url.should eq "https://staging.example.com"
    end
  end

  it "takes the address Render gave the service when no public address is set" do
    {nil, "", "https://queues.example.com"}.each do |public_url|
      with_addresses(public_url, "https://joobqui-1a2b.onrender.com") do
        config = configuration(true)
        JoobQUI::DashboardSessions.install(config, JoobQUI::Api::MemoryAuditLog.new)
        config.remote_dashboard.url.should eq(public_url.presence || "https://joobqui-1a2b.onrender.com")
      end
    end
  end

  it "is off by default, and does not start without an address or with nobody on its list" do
    Azu::CONFIG.remote_dashboard.enabled?.should be_false

    nobody = configuration(true, "https://queues.example.com")
    nobody.remote_dashboard.problem.to_s.should contain("REMOTE_DASHBOARD_PEOPLE")

    with_addresses(nil) do
      nowhere = configuration(true)
      JoobQUI::DashboardSessions.install(nowhere, JoobQUI::Api::MemoryAuditLog.new)
      nowhere.remote_dashboard.url.should eq ""
      nowhere.remote_dashboard.problem.should_not be_nil
    end
  end
end
