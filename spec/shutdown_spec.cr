require "./spec_helper"

private def step(name : String, log : Array(String), result : Bool = true, raises : Bool = false) : JoobQUI::Shutdown::Step
  {name: name, run: -> {
    log << name
    raise "#{name} broke" if raises
    result
  }}
end

module ShutdownSpec
  # The steps of a worker's drain, each one only noting its name.
  def self.recorded(order : Array(String)) : Array(JoobQUI::Shutdown::Step)
    JoobQUI::Shutdown.worker_steps.map do |step|
      name = step[:name]
      {name: name, run: -> { order << name; true }}
    end
  end

  # A server for a worker that joined by token.
  class Server
    property status = 200
    property values = {"REDIS_HOST" => "redis-1"}
    getter asked = 0

    def join : JoobQUI::Bootstrap::Join
      clock = Time.instant + JoobQUI::Bootstrap::Join::RESTART_SETTLE * 2
      started = [Time.instant]
      fetch = ->(etag : String?) {
        @asked += 1
        return JoobQUI::Bootstrap::Join::Answer.new(@status, nil, "") unless @status == 200
        tag = %("#{@values["REDIS_HOST"]}")
        return JoobQUI::Bootstrap::Join::Answer.new(304, tag, "") if etag == tag
        JoobQUI::Bootstrap::Join::Answer.new(200, tag, {v: 1, values: @values}.to_json)
      }
      # The clock reads the start, then long after: the settle time before a restart has passed.
      JoobQUI::Bootstrap::Join.new("https://q.example", "jq_join_#{"0" * 64}", Set(String).new, fetch,
        -> { started.empty? ? clock : started.pop })
    end
  end

  def self.wait(done : Channel(Nil)) : Nil
    select
    when done.receive
    when timeout(5.seconds)
      fail "the worker did not stop or restart"
    end
  end
end

describe JoobQUI::Shutdown do
  after_each { JoobQUI::Bootstrap::Join.current = nil }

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
  it "drains a worker in the documented order: schedules, workflow workers, queues, leases" do
    JoobQUI::Shutdown.worker_steps.map { |step| step[:name] }.should eq(%w[schedules workflows queues leases])
    order = [] of String
    JoobQUI::Shutdown.drain_worker(steps: ShutdownSpec.recorded(order)).should be_true
    order.should eq(%w[schedules workflows queues leases])
  end

  it "lists a worker while it runs, and takes it off the list in the first step of its drain" do
    id = "shutdown-spec:#{Random::Secure.hex(4)}"
    listed = -> { JoobQ::WorkerRegistry.all.map(&.id).includes?(id) }
    registry = JoobQUI::Shutdown.worker_registry = JoobQ::WorkerRegistry.new(id: id)
    registry.start
    deadline = Time.instant + 5.seconds
    until listed.call || Time.instant > deadline
      sleep 20.milliseconds
    end
    listed.call.should be_true
    JoobQUI::Shutdown.worker_steps.first[:run].call.should be_true
    listed.call.should be_false
  ensure
    registry.try(&.stop)
    JoobQUI::Shutdown.worker_registry = nil
  end

  it "drains a worker that joined by token, then exits 1 once its token is refused three times in a row" do
    order = [] of String
    server = ShutdownSpec::Server.new
    join = server.join
    join.start({} of String => String)
    order << "started"
    server.status = 401
    done = Channel(Nil).new(1000)
    JoobQUI::Shutdown.follow_join(join, drain: -> { JoobQUI::Shutdown.drain_worker(steps: ShutdownSpec.recorded(order)) },
      restart: -> { order << "restart"; nil }, stop: -> { order << "exit 1"; done.send(nil); nil }, every: 5.milliseconds)
    ShutdownSpec.wait(done)
    order.first(6).should eq(%w[started schedules workflows queues leases] + ["exit 1"])
    server.asked.should be >= 1 + JoobQUI::Bootstrap::Join::CONFIRMATIONS
  end

  it "drains a worker that joined by token, then starts it again (exec) once a changed bundle is confirmed" do
    order = [] of String
    server = ShutdownSpec::Server.new
    join = server.join
    join.start({} of String => String)
    server.values = {"REDIS_HOST" => "redis-2"}
    done = Channel(Nil).new(1000)
    JoobQUI::Shutdown.follow_join(join, drain: -> { JoobQUI::Shutdown.drain_worker(steps: ShutdownSpec.recorded(order)) },
      restart: -> { order << "exec"; done.send(nil); nil }, stop: -> { order << "exit 1"; nil }, every: 5.milliseconds)
    ShutdownSpec.wait(done)
    order.should eq(%w[schedules workflows queues leases exec])
    JoobQUI::Bootstrap::Join.current.should eq(join)
  end
end
