require "./access_support"
require "./workflow_support"

# joobq-pro 0.7.4 ends the message of its exceptions with ` [JQ-xxx] https://joobq.io/errors/JQ-xxx`. The API has its own
# codes (`jq_code`), so what it answers, audits and stores stays what it was: the Pro suffix never reaches a body.
private def suffixed(text : String, code : String = "JQ-720") : String
  "#{text} [#{code}] https://joobq.io/errors/#{code}"
end

private def translated(& : -> _) : Azu::Response::Error
  JoobQUI::Api::Resources::EngineErrors.translate { yield }
  raise "expected the block to raise"
rescue ex : Azu::Response::Error
  ex
end

describe JoobQUI::Api do
  describe "WorkflowPresenter#error" do
    it "words a recorded step failure without the Pro code, for the error object and for a bare string" do
      store = WfSpec.engine
      presenter = JoobQUI::Api::Resources::WorkflowPresenter.new(WfSpec::Engine::DefinitionCache.new(store))
      failure = JSON.parse({type: "EventTooLarge", message: suffixed("event is too large", "JQ-710"), retryable: false}.to_json)
      presenter.error(failure).message.should eq("event is too large")
      presenter.error(JSON.parse(suffixed("engine quarantined the run", "JQ-760").to_json)).message.should eq("engine quarantined the run")
    end
  end

  describe ".engine_message" do
    it "drops the trailing Pro code and address, and leaves any other text alone" do
      JoobQUI::Api.engine_message(JoobQPro::Workflows::ScheduleError.new("schedule s already exists")).should eq("schedule s already exists")
      JoobQUI::Api.engine_message(Exception.new(suffixed("bad cron"))).should eq("bad cron")
      JoobQUI::Api.engine_message(Exception.new("plain [JQ-1] text")).should eq("plain [JQ-1] text")
      JoobQUI::Api.engine_message(Exception.new("")).should eq("")
      JoobQUI::Api.engine_message(Exception.new(nil)).should eq("")
    end

    it "drops the suffix that names the code's entry on the documentation's error-code page" do
      moved = "bad cron [JQ-720] https://azutoolkit.org/docs/joobqui/reference/error-codes#JQ-720"
      JoobQUI::Api.engine_message(Exception.new(moved)).should eq("bad cron")
      JoobQUI::Api.engine_message(Exception.new("schedule not saved: #{moved} [JQ-721] https://azutoolkit.org/docs/joobqui/reference/error-codes#JQ-721")).should eq("schedule not saved: bad cron")
    end

    it "drops a suffix inside a wrapped message too" do
      wrapped = "schedule not saved: #{suffixed("bad cron", "JQ-720")} [JQ-720] https://joobq.io/errors/JQ-720"
      JoobQUI::Api.engine_message(Exception.new(wrapped)).should eq("schedule not saved: bad cron")
    end
  end
end

describe JoobQUI::Api::Resources::EngineErrors do
  it "answers a schedule that already exists as a 409 Conflict (the Pro suffix does not hide the ending)" do
    error = translated { raise JoobQPro::Workflows::ScheduleError.new("schedule s already exists") }
    error.should be_a(JoobQUI::Api::Conflict)
    error.message.should eq("schedule s already exists")
  end

  it "answers a paused schedule's manual start as a 409 without the engine's force hint" do
    error = translated { raise JoobQPro::Workflows::ScheduleError.new("schedule s is paused (pass force: true to start it anyway)") }
    error.should be_a(JoobQUI::Api::Conflict)
    error.message.should eq("schedule s is paused: resume it first")
  end

  it "answers any other bad schedule as a 422 whose text has no Pro suffix" do
    error = translated { raise JoobQPro::Workflows::ScheduleError.new("cron needs five fields") }
    error.should be_a(JoobQUI::Api::Invalid)
    error.message.should eq("cron needs five fields")
  end

  it "answers a missing workflow and a missing schedule with the id, as the contract has always said" do
    workflow = translated { raise JoobQPro::Workflows::WorkflowNotFound.new("x") }
    workflow.should be_a(JoobQUI::Api::NotFound)
    workflow.message.should eq(%(Workflow "x" does not exist))
    schedule = translated { raise JoobQPro::Workflows::ScheduleNotFound.new("x") }
    schedule.should be_a(JoobQUI::Api::NotFound)
    schedule.message.should eq(%(Workflow schedule "x" does not exist))
  end

  it "cleans the id it quotes" do
    translated { raise JoobQPro::Workflows::WorkflowNotFound.new("a\u0000b\nc") }.message.should eq(%(Workflow "abc" does not exist))
  end

  it "keeps the Pro suffix out of every other answer and of the registered attribute conflict" do
    [
      {JoobQPro::Workflows::AttributeError.new("tag is already registered as keyword"), 409},
      {JoobQPro::Workflows::AttributeError.new("tag is not registered"), 422},
      {JoobQPro::Workflows::MigrationConflict.new("run kept changing"), 409},
      {JoobQPro::Workflows::UnknownBuild.new("build b is unknown"), 404},
      {JoobQPro::Workflows::BuildError.new("build b is retired"), 409},
      {JoobQPro::Workflows::ScopeError.new("scope s is not declared"), 422},
      {JoobQPro::Workflows::HistoryTooLarge.new(5, 10_i64, "history is too large"), 422},
      {JoobQPro::Workflows::BuildInUse.new("build b is in use"), 409},
    ].each do |(raised, status)|
      error = translated { raise raised }
      error.status_code.should eq(status)
      error.message.to_s.should_not contain("[JQ-"), "#{raised.class}: #{error.message}"
      error.message.to_s.should_not contain("joobq.io/errors"), "#{raised.class}: #{error.message}"
      error.message.to_s.should_not contain("reference/error-codes"), "#{raised.class}: #{error.message}"
    end
  end
end
