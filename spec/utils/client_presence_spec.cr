require "../api/access_support"

# A long poll checks ClientPresence before it claims tasks: a worker that died while it waited must not be handed any.
private def eventually(&block : -> Bool) : Nil
  deadline = Time.instant + 2.seconds
  until block.call
    raise "condition not met within 2 s" if Time.instant > deadline
    sleep 10.milliseconds
  end
end

describe JoobQUI::ClientPresence do
  it "sees a connected, a closed and a sending client on a real socket" do
    server = TCPServer.new("127.0.0.1", 0)
    begin
      client = TCPSocket.new("127.0.0.1", server.local_address.port)
      accepted = server.accept
      JoobQUI::ClientPresence.gone?(accepted).should be_false # waiting, nothing sent
      client << "POST /next HTTP/1.1\r\n"
      client.flush
      eventually { accepted.peek.try(&.empty?) == false }     # the bytes arrived
      JoobQUI::ClientPresence.gone?(accepted).should be_false # a keep-alive client sending its next request
      accepted.read_line
      client.close
      eventually { JoobQUI::ClientPresence.gone?(accepted) } # its end is closed
      accepted.close
    ensure
      server.close
    end
  end

  it "leaves the tasks on the queue when the polling client is gone" do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    server = AccessSpec.server
    # The dead worker's poll waits on an empty queue; a job arrives while it waits; it is not handed to it.
    spawn do
      sleep 100.milliseconds
      ApiSpec.post("/api/v1/sdk/jobs", {queue: "presence-q", job_type: "T", payload: {a: 2}}, headers: ApiSpec::HEADER, on: server)
    end
    req = JoobQUI::Api::Endpoints::Sdk::PollTasksRequest.new("dead-worker", ["presence-q"], 1, 1500_i64)
    server.sdk_gateway.poll_tasks(req, -> { false }).tasks.should be_empty
    live = JoobQUI::Api::Endpoints::Sdk::PollTasksRequest.new("live-worker", ["presence-q"], 1, 500_i64)
    server.sdk_gateway.poll_tasks(live).tasks.size.should eq(1)
  end

  it "still makes the first claim of a poll, so a client that half-closed is served and not answered at once" do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    AccessSpec.reset
    server = AccessSpec.server
    ApiSpec.post("/api/v1/sdk/jobs", {queue: "presence-q", job_type: "T", payload: {a: 3}}, headers: ApiSpec::HEADER, on: server)
    req = JoobQUI::Api::Endpoints::Sdk::PollTasksRequest.new("half-closed", ["presence-q"], 1, 1500_i64)
    server.sdk_gateway.poll_tasks(req, -> { false }).tasks.size.should eq(1)
  end
end
