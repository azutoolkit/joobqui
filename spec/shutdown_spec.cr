require "./spec_helper"

private def step(name : String, log : Array(String), result : Bool = true, raises : Bool = false) : JoobQUI::Shutdown::Step
  {name: name, run: -> {
    log << name
    raise "#{name} broke" if raises
    result
  }}
end

describe JoobQUI::Shutdown do
  it "runs the steps in order and reports success when each one succeeded" do
    log = [] of String
    JoobQUI::Shutdown.run([step("api", log), step("leases", log), step("workflows", log), step("queues", log)]).should be_true
    log.should eq(["api", "leases", "workflows", "queues"])
  end

  it "still runs the later steps after one reported failure, and says it did not go well" do
    log = [] of String
    JoobQUI::Shutdown.run([step("workflows", log, result: false), step("queues", log)]).should be_false
    log.should eq(["workflows", "queues"])
  end

  it "still runs the later steps after one raised" do
    log = [] of String
    JoobQUI::Shutdown.run([step("api", log, raises: true), step("queues", log)]).should be_false
    log.should eq(["api", "queues"])
  end

  it "has the production order: api, workflows, queues, leases" do
    JoobQUI::Shutdown.steps(-> { }).map { |s| s[:name] }.should eq(["api", "workflows", "queues", "leases"])
  end
end
