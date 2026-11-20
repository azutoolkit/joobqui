require "./route_support"

# The live stream over real sockets: a real HTTP server in front of the handler the app uses.
private class Browser
  property user : String? = "ada"
  property signed_in = true
end

private def build(browser : Browser, **options) : JoobQUI::Api::Server
  authenticator = JoobQUI::Api::Authenticators.new([
    JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash(ApiSpec::TOKEN)]),
    JoobQUI::Api::SessionCookie.new(-> { browser.user.try { |name| JoobQUI::Api::Principal.new(name, cookie: true, alive: -> { browser.signed_in }) } }),
  ] of JoobQUI::Api::Authenticator)
  server = JoobQUI::Api::Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials,
    JoobQUI::Api::StaticQueues.new({"default" => 4}), ApiSpec.store, **options)
  server.hub.start
  server
end

private def serve(server : JoobQUI::Api::Server, &)
  http = HTTP::Server.new([server.handler])
  port = http.bind_tcp("127.0.0.1", 0).port
  spawn { http.listen }
  Fiber.yield
  yield port
ensure
  http.try(&.close)
end

# Stands where the licence gate stands in the app: it leaves the licence check on the call, as `LicensedGate` does.
private class LicenceStub
  include HTTP::Handler

  def initialize(@licensed : -> Bool, @inner : HTTP::Handler)
  end

  def call(context : HTTP::Server::Context) : Nil
    context.joobqui_licence = @licensed
    @inner.call(context)
  end
end

private def open_socket(port : Int32, headers : Hash(String, String) = ApiSpec::HEADER, path : String = "/api/v1/stream") : HTTP::WebSocket
  HTTP::WebSocket.new("ws://127.0.0.1:#{port}#{path}", HTTP::Headers.new.tap { |h| headers.each { |k, v| h[k] = v } })
end

private def listen(socket : HTTP::WebSocket) : Channel(String)
  messages = Channel(String).new(64)
  socket.on_message { |text| messages.send(text) }
  spawn { socket.run }
  messages
end

private def within(seconds : Number = 3, &) : Bool
  deadline = Time.instant + seconds.seconds
  until yield
    return false if Time.instant > deadline
    sleep 10.milliseconds
  end
  true
end

private def add(type : String) : String
  ApiSpec.store.redis.command(["XADD", JoobQ::RedisEventSink::STREAM, "*", "ts", "1", "type", type, "data", "{}"]).to_s
end

# A hub whose catch-up fails, as it would if Redis stopped answering mid-replay.
private class BrokenReplayHub < JoobQUI::Api::Stream::Hub
  def replay(since : String) : {Array(JoobQUI::Api::Stream::Entry), Bool}
    raise "Redis went away"
  end
end

describe "the live stream over a socket" do
  browser = Browser.new

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    browser.user = "ada"
    browser.signed_in = true
  end

  it "delivers events to a connected client, and answers a text ping" do
    server = build(browser)
    serve(server) do |port|
      socket = open_socket(port)
      messages = listen(socket)
      within { server.hub.size == 1 }.should be_true
      sleep 100.milliseconds

      add("job.started")
      JSON.parse(messages.receive)["type"].as_s.should eq("job.started")

      socket.send("ping")
      messages.receive.should eq("pong")
      socket.close
      server.requests.snapshot.keys.none? { |key| key[1] == "/stream" }.should be_true # one long connection, not a request
    end
  end

  it "delivers the live tick with the percentiles of each queue" do
    server = build(browser)
    redis = ApiSpec.store.redis
    redis.hset(JoobQ::Latency::KEY, "default|#{JoobQ::Latency.bucket(0.2)}", 1)
    server.latency.tick
    redis.hincrby(JoobQ::Latency::KEY, "default|#{JoobQ::Latency.bucket(0.2)}", 30)
    server.latency.tick
    serve(server) do |port|
      socket = open_socket(port)
      messages = listen(socket)
      within { server.hub.size == 1 }.should be_true

      server.hub.broadcast("metrics.tick", server.tick_payload)

      tick = JSON.parse(messages.receive)
      tick["type"].as_s.should eq("metrics.tick")
      tick["data"]["latency_by_queue"]["default"]["p99"].as_f.should be_close(200.0, 40.0)
      socket.close
    end
  end

  it "forgets a client when its socket closes" do
    server = build(browser)
    serve(server) do |port|
      socket = open_socket(port)
      spawn { socket.run }
      within { server.hub.size == 1 }.should be_true

      socket.close

      within { server.hub.size == 0 }.should be_true
    end
  end

  it "replays what a reconnecting client missed" do
    server = build(browser)
    serve(server) do |port|
      seen = add("job.started")
      add("queue.paused")

      messages = listen(open_socket(port, path: "/api/v1/stream?since=#{seen}"))

      JSON.parse(messages.receive)["type"].as_s.should eq("queue.paused")
    end
  end

  it "ignores a position that is not a stream id, and just streams from now" do
    server = build(browser)
    serve(server) do |port|
      messages = listen(open_socket(port, path: "/api/v1/stream?since=%2B5-1"))
      within { server.hub.size == 1 }.should be_true
      sleep 100.milliseconds

      add("job.started")

      JSON.parse(messages.receive)["type"].as_s.should eq("job.started")
    end
  end

  it "does not keep a client whose replay fails" do
    hub = BrokenReplayHub.new(-> : ::Redis { raise "no reader in this spec" }, ApiSpec.store.redis)
    authenticator = JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash(ApiSpec::TOKEN)])
    handler = ApiSpec::SpecRouter.new.handler(authenticator, JoobQUI::Api::Stream::Gate.new(hub))
    http = HTTP::Server.new([handler])
    port = http.bind_tcp("127.0.0.1", 0).port
    spawn { http.listen }
    Fiber.yield

    begin
      socket = open_socket(port, path: "/api/v1/stream?since=1-1")
      closed = Channel(Nil).new(1)
      socket.on_close { |_, _| closed.send(nil) }
      spawn { socket.run }

      select
      when closed.receive
      when timeout(3.seconds)
        fail "the server kept the socket open after the replay failed"
      end
      hub.size.should eq(0) # and no client was left behind in the hub
    ensure
      http.close
    end
  end

  it "refuses a handshake without credentials, and a plain request: the stream is a WebSocket route only" do
    server = build(browser)
    browser.user = nil
    serve(server) do |port|
      expect_raises(Socket::Error, /401/) { open_socket(port, {} of String => String) }

      reply = HTTP::Client.get("http://127.0.0.1:#{port}/api/v1/stream", HTTP::Headers.new.tap { |h| h["Authorization"] = "Bearer #{ApiSpec::TOKEN}" })
      reply.status_code.should eq(405)
      JSON.parse(reply.body)["error"]["code"].as_s.should eq("method_not_allowed")
    end
  end

  it "refuses a browser session coming from another origin, and accepts the console's own" do
    server = build(browser)
    serve(server) do |port|
      expect_raises(Socket::Error, /403/) { open_socket(port, {"Origin" => "http://evil.example"}) }

      socket = open_socket(port, {"Origin" => "http://127.0.0.1:#{port}"})
      spawn { socket.run }
      within { server.hub.size == 1 }.should be_true
      socket.close
    end
  end

  it "refuses new connections beyond the cap with 503" do
    server = build(browser, max_streams: 1)
    serve(server) do |port|
      first = open_socket(port)
      spawn { first.run }
      within { server.hub.size == 1 }.should be_true

      expect_raises(Socket::Error, /503/) { open_socket(port) }
      first.close
    end
  end

  it "closes a socket whose session has ended, at the next check" do
    server = build(browser, ping_every: 100.milliseconds)
    serve(server) do |port|
      socket = open_socket(port, {} of String => String) # the browser session, not a token
      closed = Channel(HTTP::WebSocket::CloseCode).new(1)
      socket.on_close { |code, _| closed.send(code) }
      spawn { socket.run }
      within { server.hub.size == 1 }.should be_true

      browser.signed_in = false # signed out, or expired

      select
      when code = closed.receive
        code.should eq(HTTP::WebSocket::CloseCode::PolicyViolation)
      when timeout(3.seconds)
        fail "the socket stayed open after the session ended"
      end
      within { server.hub.size == 0 }.should be_true
    end
  end

  it "closes a socket whose licence has lapsed, at the next check, with the session's close code" do
    licensed = true
    server = build(browser, ping_every: 100.milliseconds)
    http = HTTP::Server.new([LicenceStub.new(-> { licensed }, server.handler)] of HTTP::Handler)
    port = http.bind_tcp("127.0.0.1", 0).port
    spawn { http.listen }
    Fiber.yield
    begin
      socket = open_socket(port)
      closed = Channel({HTTP::WebSocket::CloseCode, String}).new(1)
      socket.on_close { |code, reason| closed.send({code, reason}) }
      spawn { socket.run }
      within { server.hub.size == 1 }.should be_true
      sleep 250.milliseconds
      server.hub.size.should eq(1) # a licensed stream is left alone

      licensed = false

      select
      when result = closed.receive
        result[0].should eq(HTTP::WebSocket::CloseCode::PolicyViolation)
        result[1].should eq("licence ended")
      when timeout(3.seconds)
        fail "the socket stayed open after the licence lapsed"
      end
      within { server.hub.size == 0 }.should be_true
    ensure
      http.close
    end
  end

  it "still checks the session while events flow all the time" do
    server = build(browser, ping_every: 150.milliseconds)
    serve(server) do |port|
      socket = open_socket(port, {} of String => String)
      closed = Channel(HTTP::WebSocket::CloseCode).new(1)
      socket.on_close { |code, _| closed.send(code) }
      messages = listen(socket)
      within { server.hub.size == 1 }.should be_true
      sleep 100.milliseconds
      flowing = true
      spawn do
        while flowing # an event well inside every ping interval: a timer restarted by events would never fire
          add("job.started")
          sleep 30.milliseconds
        end
      end

      browser.signed_in = false

      select
      when code = closed.receive
        code.should eq(HTTP::WebSocket::CloseCode::PolicyViolation)
      when timeout(3.seconds)
        fail "the session ended but the socket stayed open because events kept arriving"
      end
      flowing = false
      messages.close
    end
  end

  it "drops a peer that stops answering, and really closes the connection" do
    server = build(browser, ping_every: 80.milliseconds)
    serve(server) do |port|
      tcp = TCPSocket.new("127.0.0.1", port)
      tcp << "GET /api/v1/stream HTTP/1.1\r\nHost: 127.0.0.1:#{port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n" \
             "Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\nAuthorization: Bearer #{ApiSpec::TOKEN}\r\n\r\n"
      tcp.flush
      tcp.gets.to_s.should contain("101") # upgraded; from here on this peer never answers a ping
      within { server.hub.size == 1 }.should be_true

      within(3) { server.hub.size == 0 }.should be_true # silent for three intervals: dropped

      tcp.read_timeout = 2.seconds
      drained = false
      begin
        drained = tcp.read(Bytes.new(4096)) >= 0 && (loop { break true if tcp.read(Bytes.new(4096)) == 0 })
      rescue IO::Error
        drained = true
      end
      drained.should be_true # the server closed its end: the connection did not linger
      tcp.close
    end
  end

  it "keeps a healthy socket open across many ping intervals" do
    server = build(browser, ping_every: 50.milliseconds)
    serve(server) do |port|
      socket = open_socket(port)
      messages = listen(socket)
      within { server.hub.size == 1 }.should be_true
      sleep 400.milliseconds # eight ping intervals: the client's automatic pongs keep it alive

      server.hub.size.should eq(1)
      add("job.started")
      JSON.parse(messages.receive)["type"].as_s.should eq("job.started")
      socket.close
    end
  end
end
