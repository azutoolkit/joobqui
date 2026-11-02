require "../spec/api/access_support"

# What one request through the API handler costs, before and after the Azu refactor (plan phase P0, measured again
# in P2, P4 and P7). It needs the same throwaway Redis as the specs (it flushes it):
#
#   JOOBQ_ENV=test REDIS_HOST=localhost REDIS_PORT=6391 crystal run --release bench/allocations.cr
#
# For each route it sends WARMUP + ROUNDS requests through `Server#handler` (no socket, so it measures the
# application, not the kernel) and prints microseconds and heap bytes allocated per request. Bytes come from
# `GC.stats.total_bytes`, which counts every allocation since start; the median of the rounds is reported.
# The figures include building the `HTTP::Request`, the response and its buffer (the same fixed cost before and
# after the refactor), so compare runs of this file, not the absolute numbers, with other tools.
module Bench
  WARMUP = 300
  ROUNDS =   7
  BATCH  = 400

  record Case, label : String, method : String, path : String, body : String?, headers : Hash(String, String)

  CASES = [
    Case.new("GET /capabilities (public, no Redis)", "GET", "/api/v1/capabilities", nil, {} of String => String),
    Case.new("GET /openapi.json (public, large body)", "GET", "/api/v1/openapi.json", nil, {} of String => String),
    Case.new("GET /workers (authenticated, Redis)", "GET", "/api/v1/workers", nil, ApiSpec::HEADER),
    Case.new("GET /queues (authenticated, Redis)", "GET", "/api/v1/queues", nil, ApiSpec::HEADER),
    Case.new("GET /nope (authenticated, 404 envelope)", "GET", "/api/v1/nope", nil, ApiSpec::HEADER),
    Case.new("POST /session {} (public, 422 envelope)", "POST", "/api/v1/session", "{}", {} of String => String),
    # A 4 KB object with one long field: the checks a body goes through scale with its size, `{}` hides them.
    Case.new("POST /session 4 KB body (public, 422 envelope)", "POST", "/api/v1/session", %({"user":"ada","padding":"#{"x" * 4000}"}), {} of String => String),
    Case.new("POST /queues/default/pause (operator write, audited)", "POST", "/api/v1/queues/default/pause", "{}", ApiSpec::HEADER),
  ]

  # What the harness itself costs: answers 200 with a tiny JSON body and does nothing else.
  class Floor
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      context.response.content_type = "application/json"
      context.response.print(%({"ok":true}))
    end
  end

  def self.send(handler : HTTP::Handler, kase : Case) : Nil
    request = HTTP::Request.new(kase.method, kase.path, HTTP::Headers.new, kase.body)
    kase.headers.each { |name, value| request.headers[name] = value }
    request.headers["X-Requested-With"] = "joobqui"
    request.headers["Content-Type"] = "application/json" if kase.body
    io = IO::Memory.new
    response = HTTP::Server::Response.new(io)
    handler.call(HTTP::Server::Context.new(request, response))
    response.close
  end

  # {microseconds, bytes} per request for one batch.
  def self.batch(handler : HTTP::Handler, kase : Case) : {Float64, Float64}
    GC.collect
    before = GC.stats.total_bytes
    started = Time.instant
    BATCH.times { send(handler, kase) }
    elapsed = Time.instant - started
    {elapsed.total_microseconds / BATCH, (GC.stats.total_bytes - before).to_f / BATCH}
  end

  def self.median(values : Array(Float64)) : Float64
    values.sort[values.size // 2]
  end

  def self.measure(handler : HTTP::Handler, kase : Case) : {Float64, Float64, Int32}
    WARMUP.times { send(handler, kase) }
    runs = Array.new(ROUNDS) { batch(handler, kase) }
    status = probe(handler, kase)
    {median(runs.map(&.[0])), median(runs.map(&.[1])), status}
  end

  def self.probe(handler : HTTP::Handler, kase : Case) : Int32
    request = HTTP::Request.new(kase.method, kase.path, HTTP::Headers.new, kase.body)
    kase.headers.each { |name, value| request.headers[name] = value }
    request.headers["X-Requested-With"] = "joobqui"
    request.headers["Content-Type"] = "application/json" if kase.body
    response = HTTP::Server::Response.new(IO::Memory.new)
    handler.call(HTTP::Server::Context.new(request, response))
    response.status_code
  end
end

abort "refusing to run: set JOOBQ_ENV=test and point REDIS_* at a throwaway Redis (this flushes it)" unless ApiSpec.redis_up?

AccessSpec.reset
server = AccessSpec.api
puts "Crystal #{Crystal::VERSION}, #{Bench::ROUNDS} rounds x #{Bench::BATCH} requests after #{Bench::WARMUP} warm-up, median"
puts "%-58s %7s %10s %11s" % {"route", "status", "us/req", "bytes/req"}
floor = Bench::Case.new("harness floor (handler that prints {\"ok\":true})", "GET", "/api/v1/floor", nil, {} of String => String)
micros, bytes, status = Bench.measure(Bench::Floor.new, floor)
puts "%-58s %7d %10.1f %11.0f" % {floor.label, status, micros, bytes}
Bench::CASES.each do |kase|
  micros, bytes, status = Bench.measure(server.handler, kase)
  puts "%-58s %7d %10.1f %11.0f" % {kase.label, status, micros, bytes}
end
