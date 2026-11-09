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
  it "drains a worker that joined by token before it restarts or stops, in the documented order" do
    order = [] of String
    server = 401
    fetch = ->(_etag : String?) {
      return JoobQUI::Bootstrap::Join::Answer.new(server, nil, "") unless server == 200
      JoobQUI::Bootstrap::Join::Answer.new(200, %("e"), {v: 1, values: {"REDIS_HOST" => order.size.to_s}, licence: nil, pro: nil}.to_json)
    }
    server = 200
    join = JoobQUI::Bootstrap::Join.new("https://q.example", "jq_join_#{"0" * 64}", Set(String).new, fetch)
    join.start({} of String => String)
    order << "started"
    server = 401
    done = Channel(Nil).new(1000)
    JoobQUI::Shutdown.follow_join(join, drain: -> { order << "drain"; true }, restart: -> { order << "restart"; nil },
      stop: -> { order << "exit 1"; done.send(nil); nil }, every: 5.milliseconds)
    select
    when done.receive
    when timeout(5.seconds)
      fail "the worker did not stop"
    end
    order.first(3).should eq(["started", "drain", "exit 1"])
    # And the drain itself: schedules, then the workflow workers, then the queues, then the leases.
    JoobQUI::Shutdown.steps(-> { }).map { |step| step[:name] }.should eq(%w[api workflows queues leases])
  end
end
