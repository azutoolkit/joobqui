require "base64"
require "../../src/joobqui"
require "./support"

# A small reader of the text exposition format (0.0.4), strict enough to catch a malformed line.
module PromText
  record Sample, name : String, labels : Hash(String, String), value : Float64

  class Parsed
    getter types = {} of String => String
    getter helps = {} of String => String
    getter samples = [] of Sample

    def named(name : String) : Array(Sample)
      samples.select { |s| s.name == name }
    end

    def value(name : String, **labels) : Float64?
      wanted = labels.to_h.transform_keys(&.to_s)
      named(name).find { |s| wanted.all? { |k, v| s.labels[k]? == v } }.try(&.value)
    end
  end

  def self.parse(text : String) : Parsed
    parsed = Parsed.new
    text.should end_with("\n")
    text.each_line do |line|
      next if line.empty?
      if line.starts_with?("# HELP ")
        name, _, help = line[7..].partition(' ')
        parsed.helps[name] = help
      elsif line.starts_with?("# TYPE ")
        name, _, type = line[7..].partition(' ')
        %w[counter gauge histogram summary untyped].should contain(type)
        parsed.types[name] = type
      else
        parsed.samples << sample(line)
      end
    end
    parsed.samples.each { |s| family_of(s.name, parsed.types).should_not be_nil }
    parsed
  end

  # The declared family a sample line belongs to (`x_bucket` belongs to histogram `x`).
  def self.family_of(name : String, types : Hash(String, String)) : String?
    return name if types.has_key?(name)
    base = name.sub(/_(bucket|sum|count)$/, "")
    base if types[base]? == "histogram"
  end

  def self.sample(line : String) : Sample
    reader = Char::Reader.new(line)
    name = String.build do |s|
      while reader.current_char.ascii_alphanumeric? || reader.current_char.in?('_', ':')
        s << reader.current_char
        reader.next_char
      end
    end
    name.should match(/\A[a-zA-Z_:][a-zA-Z0-9_:]*\z/)
    labels = {} of String => String
    if reader.current_char == '{'
      reader.next_char
      until reader.current_char == '}'
        key = String.build do |s|
          while reader.current_char != '='
            s << reader.current_char
            reader.next_char
          end
        end
        key.should match(/\A[a-zA-Z_][a-zA-Z0-9_]*\z/)
        reader.next_char
        reader.current_char.should eq('"')
        reader.next_char
        labels[key] = String.build do |s|
          until reader.current_char == '"'
            if reader.current_char == '\\'
              reader.next_char
              s << case (c = reader.current_char)
              when 'n'       then '\n'
              when '\\', '"' then c
              else                raise "bad escape \\#{c} in #{line}"
              end
            else
              # A plain check, not an expectation: this runs once per character of every label value, and an expectation
              # allocates several objects each time (the 200 queue example below parses thousands of lines).
              raise "raw newline in a label value of #{line}" if reader.current_char == '\n'
              s << reader.current_char
            end
            reader.next_char
          end
        end
        reader.next_char
        reader.next_char if reader.current_char == ','
      end
      reader.next_char
    end
    reader.current_char.should eq(' ')
    raw = line[(reader.pos + 1)..]
    value = raw == "+Inf" ? Float64::INFINITY : raw == "NaN" ? Float64::NAN : raw.to_f
    Sample.new(name, labels, value)
  end

  # Every histogram: buckets cumulative and non-decreasing, ending at +Inf, which equals _count.
  def self.check_histograms(parsed : Parsed) : Nil
    parsed.types.each do |name, type|
      next unless type == "histogram"

      parsed.named("#{name}_bucket").group_by { |s| s.labels.reject("le") }.each do |labels, buckets|
        buckets.last.labels["le"].should eq("+Inf")
        buckets.map(&.value).should eq(buckets.map(&.value).sort)
        count = parsed.named("#{name}_count").find { |s| s.labels == labels }.not_nil!
        buckets.last.value.should eq(count.value)
      end
    end
  end
end

# `/metrics` is its own handler in front of the API's, so `ApiSpec.call` does not reach it.
private def metrics_call(method : String, headers : Hash(String, String) = ApiSpec::HEADER, on : JoobQUI::Api::Server = ApiSpec.server) : ApiSpec::Reply
  request = HTTP::Request.new(method, "/metrics")
  headers.each { |k, v| request.headers[k] = v }
  io = IO::Memory.new
  response = HTTP::Server::Response.new(io)
  on.metrics.call(HTTP::Server::Context.new(request, response))
  response.close
  parsed = HTTP::Client::Response.from_io(IO::Memory.new(io.to_s), ignore_body: method == "HEAD")
  ApiSpec::Reply.new(parsed.status_code, parsed.headers, parsed.body)
end

private def scrape(server : JoobQUI::Api::Server = ApiSpec.server) : PromText::Parsed
  reply = metrics_call("GET", on: server)
  reply.status.should eq(200)
  reply.headers["Content-Type"].should eq("text/plain; version=0.0.4; charset=utf-8")
  PromText.parse(reply.body)
end

private def fresh_server : JoobQUI::Api::Server
  ApiSpec.build_server(JoobQUI::Api::SignUp::Open)
end

private def position(handlers : Array(HTTP::Handler), type : T.class) : Int32 forall T
  handlers.index(&.is_a?(T)).not_nil!
end

# Runs a GET /metrics through the real pipeline; says whether the request got past it to the application.
private def through(stack : Array(HTTP::Handler), headers : Hash(String, String)) : {HTTP::Client::Response, Bool}
  reached = false
  last = ->(_context : HTTP::Server::Context) do
    reached = true
    nil
  end
  request = HTTP::Request.new("GET", "/metrics")
  headers.each { |k, v| request.headers[k] = v }
  io = IO::Memory.new
  response = HTTP::Server::Response.new(io)
  HTTP::Server.build_middleware(stack, last).call(HTTP::Server::Context.new(request, response))
  response.close
  {HTTP::Client::Response.from_io(IO::Memory.new(io.to_s)), reached}
end

describe JoobQUI::Api::Metrics do
  describe JoobQUI::Api::Metrics::Requests do
    it "counts durations into inclusive buckets, keeps the slow ones for +Inf only, and sums them" do
      requests = JoobQUI::Api::Metrics::Requests.new
      [0.005, 0.0051, 0.3, 10.0, 10.5, 42.0].each { |seconds| requests.observe("GET", "/queues", 200, seconds) }
      collector = JoobQUI::Api::Metrics::Collector.new(->(_limit : Int32) { [] of JoobQUI::Api::Views::Queue }, -> { {} of String => Int64 },
        -> { {} of String => Array(Int64) }, -> { 0 }, -> { {} of String => Int64 }, requests, {} of String => String)

      parsed = PromText.parse(collector.render)
      PromText.check_histograms(parsed)
      name = "joobqui_api_request_duration_seconds_bucket"
      bucket = ->(le : String) { parsed.value(name, le: le, method: "GET", route: "/queues", status_class: "2xx") }
      bucket.call("0.005").should eq(1) # a duration equal to the bound is in it
      bucket.call("0.01").should eq(2)
      bucket.call("0.25").should eq(2)
      bucket.call("0.5").should eq(3)
      bucket.call("1").should eq(3) # bounds print without a trailing ".0"
      bucket.call("10").should eq(4)
      bucket.call("+Inf").should eq(6) # 10.5 and 42 are only here
      parsed.value("joobqui_api_request_duration_seconds_count", method: "GET", route: "/queues", status_class: "2xx").should eq(6)
      parsed.value("joobqui_api_request_duration_seconds_sum", method: "GET", route: "/queues", status_class: "2xx").not_nil!.should be_close(62.8101, 1e-9)
    end

    it "labels odd verbs OTHER and groups status codes by class" do
      requests = JoobQUI::Api::Metrics::Requests.new
      requests.observe("BREW", "unmatched", 418, 0.1)
      requests.observe("GET", "/queues", 503, 0.1)
      requests.snapshot.keys.sort!.should eq([{"GET", "/queues", "5xx"}, {"OTHER", "unmatched", "4xx"}])
    end
  end

  describe JoobQUI::Api::Metrics::Collector do
    it "leaves out queues past the cap and says so" do
      names = (1..(JoobQUI::Api::Metrics::Collector::MAX_QUEUES + 5)).map { |i| "q#{i.to_s.rjust(3, '0')}" }
      views = names.map { |name| JoobQUI::Api::Views::Queue.new(name, 1_i64, 0_i64, 0_i64, 0, 0, 1, false, nil, 0.0) }
      counts = names.to_h { |name| {name, 1_i64} }
      render = ->(queues : Array(JoobQUI::Api::Views::Queue), counts : Hash(String, Int64)) do
        PromText.parse(JoobQUI::Api::Metrics::Collector.new(->(limit : Int32) { queues.first(limit) }, -> { counts }, -> { {} of String => Array(Int64) },
          -> { 0 }, -> { {} of String => Int64 }, JoobQUI::Api::Metrics::Requests.new, {} of String => String).render)
      end

      parsed = render.call(views, counts)
      parsed.named("joobqui_queue_size").size.should eq(JoobQUI::Api::Metrics::Collector::MAX_QUEUES)
      parsed.named("joobqui_jobs_processed_total").size.should eq(JoobQUI::Api::Metrics::Collector::MAX_QUEUES)
      parsed.value("joobqui_metrics_truncated").should eq(1)

      render.call(views.first(3), counts.first(3).to_h).value("joobqui_metrics_truncated").should eq(0)
    end
  end

  describe JoobQUI::Api::Metrics::Memo do
    it "reads once within its time to live and again after it" do
      reads = 0
      memo = JoobQUI::Api::Metrics::Memo.new(50.milliseconds) { reads += 1 }
      memo.call.should eq(1)
      memo.call.should eq(1)
      sleep 80.milliseconds
      memo.call.should eq(2)
    end
  end

  describe JoobQUI::Api::Metrics::Text do
    it "escapes label values: backslash, double quote and line feed" do
      JoobQUI::Api::Metrics::Text.escape(%(a"b\\c\nd)).should eq(%(a\\"b\\\\c\\nd))
      io = IO::Memory.new
      JoobQUI::Api::Metrics::Text.new(io).sample("x", 1, {"queue" => %(we"ird\\q\nname)})
      io.to_s.should eq(%(x{queue="we\\"ird\\\\q\\nname"} 1\n))
    end

    it "writes numbers the way Prometheus reads them" do
      JoobQUI::Api::Metrics::Text.number(Float64::INFINITY).should eq("+Inf")
      JoobQUI::Api::Metrics::Text.number(Float64::NAN).should eq("NaN")
      JoobQUI::Api::Metrics::Text.number(3_i64).should eq("3")
      JoobQUI::Api::Metrics::Text.number(0.25).should eq("0.25")
    end
  end

  it "renders every family in a form a parser accepts, with a queue name that needs escaping" do
    queues = [JoobQUI::Api::Views::Queue.new(%(we"ird\\q\nname), 3_i64, 1_i64, 2_i64, 4, 2, 6, true, nil, 0.0)]
    counts = Array(Int64).new(JoobQ::Latency::BUCKET_COUNT, 0_i64)
    counts[0], counts[10], counts[JoobQ::Latency::OVERFLOW] = 2_i64, 3_i64, 1_i64
    collector = JoobQUI::Api::Metrics::Collector.new(->(_limit : Int32) { queues }, -> { {"default" => 9_i64} }, -> { {"default" => counts} },
      -> { 2 }, -> { {"running" => 4_i64, "failed" => 1_i64} }, JoobQUI::Api::Metrics::Requests.new,
      {"joobq" => "1.2.3", "joobq_pro" => "4.5.6", "joobqui" => "0.9.0"}, Time.unix(1_700_000_000))

    parsed = PromText.parse(collector.render)
    PromText.check_histograms(parsed)

    weird = %(we"ird\\q\nname)
    parsed.value("joobqui_queue_size", queue: weird).should eq(3)
    parsed.value("joobqui_queue_processing", queue: weird).should eq(1)
    parsed.value("joobqui_queue_dead", queue: weird).should eq(2)
    parsed.value("joobqui_queue_concurrency", queue: weird).should eq(6)
    parsed.value("joobqui_queue_paused", queue: weird).should eq(1)
    parsed.value("joobqui_jobs_processed_total", queue: "default").should eq(9)
    parsed.value("joobqui_workers_registered").should eq(2)
    parsed.value("joobqui_workflows", status: "running").should eq(4)
    parsed.value("joobqui_process_start_time_seconds").should eq(1_700_000_000)
    parsed.value("joobqui_build_info", version: "0.9.0", joobq_version: "1.2.3", joobq_pro_version: "4.5.6").should eq(1)
    parsed.types["joobqui_jobs_processed_total"].should eq("counter")
    parsed.types["joobqui_job_duration_seconds"].should eq("histogram")

    # cumulative: 2 in the first bucket, 5 by bucket 10, all 6 at +Inf (the overflow bucket only counts there)
    buckets = parsed.named("joobqui_job_duration_seconds_bucket")
    buckets.size.should eq(JoobQ::Latency::LAST_BUCKET + 2)
    buckets.first.value.should eq(2)
    buckets[10].value.should eq(5)
    buckets[JoobQ::Latency::LAST_BUCKET].value.should eq(5)
    buckets.last.value.should eq(6)
    parsed.value("joobqui_job_duration_seconds_count", queue: "default").should eq(6)
    parsed.named("joobqui_job_duration_seconds_sum").should be_empty # JoobQ does not record durations' sum
  end

  describe "GET /metrics" do
    before_each do
      pending!("Redis not reachable") unless ApiSpec.redis_up?
      ApiSpec.reset
    end

    it "reports queues, processed counters, latency buckets, workers and workflows from Redis" do
      redis = ApiSpec.store.redis
      ApiSpec.store.enqueue(ApiSpecJob.new("default"))
      ApiSpec.store.enqueue(ApiSpecJob.new("default"))
      ApiSpec.store.set_paused("mailers", true)
      redis.hset("joobq:stats:processed", "default", "42")
      redis.hset(JoobQ::Latency::KEY, "default|5", "7")
      redis.hset(JoobQ::Latency::KEY, "default|8", "3")

      parsed = scrape
      PromText.check_histograms(parsed)
      parsed.value("joobqui_queue_size", queue: "default").should eq(2)
      parsed.value("joobqui_queue_paused", queue: "mailers").should eq(1)
      parsed.value("joobqui_queue_paused", queue: "default").should eq(0)
      parsed.value("joobqui_queue_concurrency", queue: "default").should eq(4)
      parsed.value("joobqui_jobs_processed_total", queue: "default").should eq(42)
      parsed.value("joobqui_job_duration_seconds_count", queue: "default").should eq(10)
      parsed.value("joobqui_workers_registered").should eq(0)
      parsed.value("joobqui_workflows", status: "running").should eq(0)
      parsed.named("joobqui_workflows").size.should eq(JoobQPro::Workflows::WorkflowStatus.values.size)
      parsed.value("joobqui_build_info", version: "spec").should eq(1)
    end

    it "counts the workflows that retention deleted, from the total the instances keep in Redis" do
      parsed = scrape
      parsed.types["joobqui_workflow_pruned_total"].should eq("counter")
      parsed.value("joobqui_workflow_pruned_total").should eq(0)

      ApiSpec.store.redis.hincrby(JoobQUI::Api::Retention::WORKFLOW_KEY, "total", 7)

      scrape.value("joobqui_workflow_pruned_total").should eq(7)
    end

    it "counts API calls by method, route pattern and status class, never by raw path" do
      server = fresh_server
      ApiSpec.post("/api/v1/queues/default/pause", on: server).status.should eq(204)
      ApiSpec.post("/api/v1/queues/mailers/pause", on: server).status.should eq(204)
      ApiSpec.get("/api/v1/queues", on: server).status.should eq(200)
      ApiSpec.get("/api/v1/queues/nope/pause", on: server).status.should eq(405)
      ApiSpec.get("/api/v1/never/heard/of/%22it%22", on: server).status.should eq(404)
      ApiSpec.get("/api/v1/queues", headers: {} of String => String, on: server).status.should eq(401)

      parsed = scrape(server)
      PromText.check_histograms(parsed)
      parsed.value("joobqui_api_requests_total", method: "POST", route: "/queues/:name/pause", status_class: "2xx").should eq(2)
      parsed.value("joobqui_api_requests_total", method: "GET", route: "/queues", status_class: "2xx").should eq(1)
      parsed.value("joobqui_api_requests_total", method: "GET", route: "/queues/:name/pause", status_class: "4xx").should eq(1) # the 405 names its route
      parsed.value("joobqui_api_requests_total", method: "GET", route: "unmatched", status_class: "4xx").should eq(2)           # a 404, and a 401 (refused before routing)
      parsed.value("joobqui_api_request_duration_seconds_count", method: "POST", route: "/queues/:name/pause", status_class: "2xx").should eq(2)
      parsed.named("joobqui_api_requests_total").each { |s| s.labels["route"].should_not contain("nope") }
      parsed.named("joobqui_api_request_duration_seconds_sum").all? { |s| s.value >= 0 }.should be_true
    end

    it "does not count the scrape itself, nor the live stream" do
      server = fresh_server
      ApiSpec.get("/api/v1/stream", on: server) # not a WebSocket upgrade, but the path is the stream's either way
      scrape(server)
      scrape(server).named("joobqui_api_requests_total").should be_empty
    end

    it "answers a bare 503 when collecting fails, for Redis and for anything else" do
      [::Redis::Error.new("down"), Exception.new("boom")].each do |failure|
        collector = JoobQUI::Api::Metrics::Collector.new(->(_limit : Int32) { raise failure }, -> { {} of String => Int64 },
          -> { {} of String => Array(Int64) }, -> { 0 }, -> { {} of String => Int64 }, JoobQUI::Api::Metrics::Requests.new, {} of String => String)
        handler = JoobQUI::Api::Metrics::Handler.new(JoobQUI::Api::BearerTokens.new([JoobQUI::Api::BearerTokens.hash("t")]), collector)
        request = HTTP::Request.new("GET", "/metrics", HTTP::Headers{"Authorization" => "Bearer t"})
        io = IO::Memory.new
        response = HTTP::Server::Response.new(io)
        handler.call(HTTP::Server::Context.new(request, response))
        response.close
        parsed = HTTP::Client::Response.from_io(IO::Memory.new(io.to_s))
        parsed.status_code.should eq(503)
        parsed.body.should be_empty
      end
    end

    it "answers HEAD like GET without the body" do
      reply = metrics_call("HEAD")
      reply.status.should eq(200)
      reply.headers["Content-Type"].should eq("text/plain; version=0.0.4; charset=utf-8")
      reply.body.should be_empty
    end

    describe "access" do
      it "answers 401 with nothing to read to anyone who is not signed in or has no valid token" do
        [{} of String => String, {"Authorization" => "Bearer nope"}, {"Authorization" => "Basic #{Base64.strict_encode("x:y")}"}].each do |headers|
          reply = metrics_call("GET", headers: headers)
          reply.status.should eq(401)
          reply.body.should be_empty
          reply.headers["WWW-Authenticate"].should start_with("Bearer")
        end
      end

      it "lets a signed-in viewer scrape" do
        ApiSpec.browser.user = "ada@example.com"
        reply = metrics_call("GET", headers: {} of String => String)
        reply.status.should eq(200)
        PromText.parse(reply.body).value("joobqui_build_info", version: "spec").should eq(1)
      end

      it "lets a viewer token scrape" do
        token = "viewer-token"
        authenticator = JoobQUI::Api::BearerTokens.parse("#{JoobQUI::Api::BearerTokens.hash(token)}:viewer")
        server = JoobQUI::Api::Server.new(authenticator, {"joobqui" => "spec"}, ApiSpec.credentials,
          JoobQUI::Api::StaticQueues.new({"default" => 1}), ApiSpec.store)
        metrics_call("GET", headers: {"Authorization" => "Bearer #{token}"}, on: server).status.should eq(200)
      end

      it "only reads: other methods are refused and Redis is left as it was" do
        ApiSpec.store.enqueue(ApiSpecJob.new("default"))
        redis = ApiSpec.store.redis
        before = redis.keys("*").map(&.to_s).sort!
        sizes = {ApiSpec.store.queue_size("default"), redis.hgetall("joobq:stats:processed").size}

        %w[POST PUT DELETE PATCH].each { |verb| metrics_call(verb).status.should eq(405) }
        scrape
        scrape

        redis.keys("*").map(&.to_s).sort!.should eq(before)
        {ApiSpec.store.queue_size("default"), redis.hgetall("joobq:stats:processed").size}.should eq(sizes)
      end

      it "refuses unauthenticated writes before looking at the method" do
        metrics_call("POST", headers: {} of String => String).status.should eq(401)
      end
    end
  end

  describe "in the request pipeline" do
    stack = nil.as(Array(HTTP::Handler)?)

    before_each do
      pending!("Redis not reachable") unless ApiSpec.redis_up?
      ApiSpec.reset
      stack ||= JoobQUI.handler_stack(ApiSpec.server)
    end

    it "sits after the session handlers and in front of the API, and is on the session whitelist" do
      handlers = stack.not_nil!

      position(handlers, JoobQUI::Api::Metrics::Handler).should be > position(handlers, JoobQUI::Handlers::SessionManager)
      position(handlers, JoobQUI::Api::Metrics::Handler).should be > position(handlers, JoobQUI::Handlers::Authentication)
      position(handlers, JoobQUI::Api::Metrics::Handler).should be < position(handlers, JoobQUI::Api::Handler)
      position(handlers, JoobQUI::Api::Metrics::Handler).should be < position(handlers, JoobQUI::Handlers::JoobQGuard)
      JoobQUI::SESSION_WHITELIST_REGEX.matches?("/metrics").should be_true
      JoobQUI::SESSION_WHITELIST_REGEX.matches?("/metrics/extra").should be_false
    end

    it "is not public: without credentials it is a bare 401 (not a redirect) and nothing behind it runs" do
      response, reached = through(stack.not_nil!, {} of String => String)

      response.status_code.should eq(401)
      response.headers["Location"]?.should be_nil
      response.body.should be_empty
      reached.should be_false
    end

    it "serves a scraper with a bearer token without a session" do
      response, reached = through(stack.not_nil!, ApiSpec::HEADER)

      response.status_code.should eq(200)
      reached.should be_false
      PromText.parse(response.body).value("joobqui_build_info", version: "spec").should eq(1)
    end
  end
end
