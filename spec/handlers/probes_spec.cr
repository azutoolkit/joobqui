require "spec"
require "../../src/joobqui"

alias ProbeChecks = Hash(String, Proc(Bool))

private record Probed, response : HTTP::Client::Response, tail : String, reached : Bool

# Runs one request through the handler, with a last handler that records whether the request got past it.
private def probe(checks : ProbeChecks, path : String, method : String = "GET", ttl : Time::Span = 1.second, timeout : Time::Span = 500.milliseconds, handler : JoobQUI::Handlers::Probes? = nil) : Probed
  reached = false
  last = ->(_context : HTTP::Server::Context) do
    reached = true
    nil
  end
  probes = handler || JoobQUI::Handlers::Probes.new(checks, ttl: ttl, timeout: timeout)
  chain = HTTP::Server.build_middleware([probes] of HTTP::Handler, last)
  io = IO::Memory.new
  context = HTTP::Server::Context.new(HTTP::Request.new(method, path), HTTP::Server::Response.new(io))
  chain.call(context)
  context.response.close
  raw = io.to_s
  response = HTTP::Client::Response.from_io(IO::Memory.new(raw), ignore_body: method == "HEAD")
  Probed.new(response, raw.partition("\r\n\r\n")[2], reached)
end

private def counting(calls : Hash(String, Int32), name : String, result : Bool = true) : Proc(Bool)
  calls[name] = 0
  -> : Bool do
    calls[name] += 1
    result
  end
end

describe JoobQUI::Handlers::Probes do
  describe "/healthz" do
    it "answers GET with 200 JSON and calls no check" do
      calls = {} of String => Int32
      checks = ProbeChecks{"redis" => counting(calls, "redis")}
      result = probe(checks, "/healthz")
      result.response.status_code.should eq 200
      result.response.headers["Content-Type"].should contain "application/json"
      result.response.body.should eq %({"status":"ok"})
      calls["redis"].should eq 0
      result.reached.should be_false
    end

    it "answers HEAD with 200 and an empty body" do
      result = probe(ProbeChecks.new, "/healthz", "HEAD")
      result.response.status_code.should eq 200
      result.response.headers["Content-Type"].should contain "application/json"
      ["", "0\r\n\r\n"].should contain result.tail
    end
  end

  describe "/readyz" do
    it "answers 200 when every check passes, for GET and HEAD" do
      calls = {} of String => Int32
      checks = ProbeChecks{"redis" => counting(calls, "redis"), "database" => counting(calls, "database")}
      get = probe(checks, "/readyz", ttl: 0.seconds)
      get.response.status_code.should eq 200
      get.response.body.should eq %({"status":"ok"})
      head = probe(checks, "/readyz", "HEAD", ttl: 0.seconds)
      head.response.status_code.should eq 200
      ["", "0\r\n\r\n"].should contain head.tail
    end

    it "answers 503 naming each check in order when one fails" do
      calls = {} of String => Int32
      checks = ProbeChecks{"redis" => counting(calls, "redis"), "database" => counting(calls, "database", false)}
      result = probe(checks, "/readyz")
      result.response.status_code.should eq 503
      result.response.headers["Content-Type"].should contain "application/json"
      result.response.body.should eq %({"status":"unavailable","checks":{"redis":"ok","database":"fail"}})
      probe(checks, "/readyz", "HEAD", ttl: 0.seconds).response.status_code.should eq 503
    end

    it "counts a check that raises as failed and leaks nothing of the exception" do
      checks = ProbeChecks{"redis" => -> : Bool { raise "boom redis.internal.example:6379 v7.2" }}
      result = probe(checks, "/readyz")
      result.response.status_code.should eq 503
      result.response.body.should eq %({"status":"unavailable","checks":{"redis":"fail"}})
      result.response.body.should_not contain "boom"
      result.response.body.should_not contain "internal"
    end

    it "counts a check slower than the timeout as failed, without waiting for it" do
      checks = ProbeChecks{"redis" => -> : Bool { sleep 300.milliseconds; true }}
      result = nil
      elapsed = Time.measure { result = probe(checks, "/readyz", timeout: 50.milliseconds) }
      elapsed.should be < 200.milliseconds
      result.not_nil!.response.status_code.should eq 503
      result.not_nil!.response.body.should eq %({"status":"unavailable","checks":{"redis":"fail"}})
    end

    it "caches the result for the ttl" do
      calls = {} of String => Int32
      checks = ProbeChecks{"redis" => counting(calls, "redis"), "database" => counting(calls, "database")}
      handler = JoobQUI::Handlers::Probes.new(checks, ttl: 1.minute)
      2.times { probe(checks, "/readyz", handler: handler).response.status_code.should eq 200 }
      calls.should eq({"redis" => 1, "database" => 1})
    end

    it "checks again on every request when the ttl is zero" do
      calls = {} of String => Int32
      checks = ProbeChecks{"redis" => counting(calls, "redis")}
      handler = JoobQUI::Handlers::Probes.new(checks, ttl: 0.seconds)
      2.times { probe(checks, "/readyz", handler: handler) }
      calls["redis"].should eq 2
    end
  end

  describe "methods and headers" do
    {"/healthz", "/readyz"}.each do |path|
      {"POST", "PUT", "DELETE"}.each do |method|
        it "answers #{method} #{path} with 405 and Allow" do
          result = probe(ProbeChecks.new, path, method)
          result.response.status_code.should eq 405
          result.response.headers["Allow"].should eq "GET, HEAD"
          result.response.headers["Cache-Control"].should eq "no-store"
          result.reached.should be_false
        end
      end

      it "sets Cache-Control: no-store on #{path}" do
        probe(ProbeChecks.new, path).response.headers["Cache-Control"].should eq "no-store"
      end
    end
  end

  describe "other paths" do
    ["/healthzz", "/readyz/x", "/", "/api/v1/queues"].each do |path|
      it "passes #{path} to the next handler untouched" do
        result = probe(ProbeChecks.new, path)
        result.reached.should be_true
        result.response.headers["Cache-Control"]?.should be_nil
      end
    end

    it "answers the probes with no cookie or Authorization header" do
      probe(ProbeChecks.new, "/healthz").response.status_code.should eq 200
      probe(ProbeChecks.new, "/readyz").response.status_code.should eq 200
    end
  end
end
