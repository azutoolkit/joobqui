require "../api/support"

private def run(days : Int32?) : String
  settings = JoobQUI::Api::Retention::Settings.new(days.try(&.days))
  tasks = Azu::AppTasks.new
  JoobQUI::DashboardTasks.define(tasks, JoobQUI::Api::Retention.new(ApiSpec.store.redis, JoobQUI::Api::MemoryAuditLog.new, settings))
  tasks["retention:run"].remote?.should be_true
  String.build { |output| tasks.run("retention:run", output: output) }
end

describe JoobQUI::DashboardTasks do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    JoobQ::DeadLetterQueue.add(ApiSpec.store.redis, (Time.utc - 40.days).to_unix_ms, [%({"jid":"a","queue":"default"})])
  end

  it "deletes the dead letters that are older than the retention" do
    run(30).should start_with "Deleted 1 dead letters older than 30 days."
    JoobQ::DeadLetterQueue.new(ApiSpec.store.redis).count.should eq 0
  end

  it "deletes nothing when no retention is set" do
    run(nil).should eq "JOOBQUI_DLQ_RETENTION_DAYS is not set: dead letters are kept.\n"
    JoobQ::DeadLetterQueue.new(ApiSpec.store.redis).count.should eq 1
  end
end
