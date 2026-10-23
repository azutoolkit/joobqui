require "http"

module JoobQUI::Api::Metrics
  CONTENT_TYPE = "text/plain; version=0.0.4; charset=utf-8"

  # Request counts and durations of `/api/v1`, kept in memory (Prometheus is the history; a restart starts the
  # counters again, which `rate()` handles). The labels are bounded on purpose: the verb (anything unusual is
  # "OTHER"), the route pattern (`/queues/:name/pause`, never the raw path; calls that match no route are
  # "unmatched") and the status class (`2xx`).
  class Requests
    BUCKETS = [0.005, 0.01, 0.025, 0.05, 0.1, 0.25, 0.5, 1.0, 2.5, 5.0, 10.0]
    METHODS = %w[GET HEAD POST PUT PATCH DELETE OPTIONS]

    # Counts per bucket are not cumulative here; `Text#histogram` adds them up.
    record Series, count : Int64, sum : Float64, buckets : Array(Int64)

    alias Key = {String, String, String}

    @lock = Sync::Mutex.new
    @series = {} of Key => Series

    def observe(method : String, route : String, status : Int32, seconds : Float64) : Nil
      key = {METHODS.includes?(method) ? method : "OTHER", route, "#{status // 100}xx"}
      index = BUCKETS.index { |bound| seconds <= bound }
      @lock.synchronize do
        current = @series[key]? || Series.new(0_i64, 0.0, Array(Int64).new(BUCKETS.size, 0_i64))
        buckets = current.buckets.dup
        buckets[index] += 1 if index
        @series[key] = Series.new(current.count + 1, current.sum + seconds, buckets)
      end
    end

    # The series are immutable, so a shallow copy is a snapshot and rendering does not hold the lock requests need.
    def snapshot : Hash(Key, Series)
      @lock.synchronize { @series.dup }
    end
  end

  # Writes the text exposition format, version 0.0.4: `# HELP`, `# TYPE`, then one line per sample.
  class Text
    def initialize(@io : IO)
    end

    def family(name : String, type : String, help : String, & : ->) : Nil
      @io << "# HELP " << name << ' ' << escape_help(help) << '\n'
      @io << "# TYPE " << name << ' ' << type << '\n'
      yield
    end

    def sample(name : String, value, labels : Hash(String, String) = {} of String => String) : Nil
      @io << name
      unless labels.empty?
        @io << '{'
        labels.each_with_index do |(label, text), i|
          @io << ',' if i > 0
          @io << label << "=\"" << Text.escape(text) << '"'
        end
        @io << '}'
      end
      @io << ' ' << Text.number(value) << '\n'
    end

    # `_bucket{le}` lines, cumulative, ending at `+Inf`, then `_count` (and `_sum` when it is known).
    def histogram(name : String, labels : Hash(String, String), bounds : Array(String), counts : Array(Int64),
                  total : Int64, sum : Float64? = nil) : Nil
      running = 0_i64
      bounds.each_with_index do |bound, i|
        running += counts[i]
        sample("#{name}_bucket", running, labels.merge({"le" => bound}))
      end
      sample("#{name}_bucket", total, labels.merge({"le" => "+Inf"}))
      sample("#{name}_sum", sum, labels) if sum
      sample("#{name}_count", total, labels)
    end

    # Label values: backslash, double quote and line feed are escaped, anything else is sent as is (UTF-8).
    def self.escape(value : String) : String
      value.gsub { |c| c == '\\' ? "\\\\" : c == '"' ? "\\\"" : c == '\n' ? "\\n" : c }
    end

    def self.number(value) : String
      case value
      when Float
        value.nan? ? "NaN" : value.infinite? ? (value > 0 ? "+Inf" : "-Inf") : value.to_s
      else value.to_s
      end
    end

    # In HELP text only backslash and line feed are escaped.
    private def escape_help(text : String) : String
      text.gsub { |c| c == '\\' ? "\\\\" : c == '\n' ? "\\n" : c }
    end
  end

  # Reads the current state and renders it. Everything read is bounded by the number of queues, workers or
  # workflow statuses: counters and lengths, never a scan of jobs.
  class Collector
    def initialize(@queues : -> Array(Views::Queue), @processed : -> Hash(String, Int64),
                   @latency : -> Hash(String, Array(Int64)), @workers : -> Int32,
                   @workflows : -> Hash(String, Int64), @requests : Requests, @versions : Hash(String, String),
                   @started_at : Time = Time.utc)
    end

    def render : String
      String.build do |io|
        text = Text.new(io)
        queues(text)
        processed(text)
        latency(text)
        text.family("joobqui_workers_registered", "gauge", "Workers that have registered with Redis and are alive.") do
          text.sample("joobqui_workers_registered", @workers.call)
        end
        text.family("joobqui_workflows", "gauge", "Workflows by status.") do
          @workflows.call.each { |status, count| text.sample("joobqui_workflows", count, {"status" => status}) }
        end
        requests(text)
        text.family("joobqui_build_info", "gauge", "Versions of the running build; the value is always 1.") do
          labels = @versions.to_a.to_h { |(name, version)| {name == "joobqui" ? "version" : "#{name}_version", version} }
          text.sample("joobqui_build_info", 1, labels.merge({"crystal_version" => Crystal::VERSION}))
        end
        text.family("joobqui_process_start_time_seconds", "gauge", "Start time of the process, seconds since the Unix epoch.") do
          text.sample("joobqui_process_start_time_seconds", @started_at.to_unix)
        end
      end
    end

    private def queues(text : Text) : Nil
      all = @queues.call
      {
        {"joobqui_queue_size", "Jobs waiting in the queue.", ->(q : Views::Queue) { q.size }},
        {"joobqui_queue_processing", "Jobs being worked on.", ->(q : Views::Queue) { q.processing }},
        {"joobqui_queue_dead", "Dead-lettered jobs of the queue.", ->(q : Views::Queue) { q.dead }},
        {"joobqui_queue_paused", "1 while the queue is paused.", ->(q : Views::Queue) { q.paused ? 1 : 0 }},
        {"joobqui_queue_concurrency", "Workers the queue is set to run.", ->(q : Views::Queue) { q.concurrency }},
      }.each do |(name, help, value)|
        text.family(name, "gauge", help) { all.each { |q| text.sample(name, value.call(q), {"queue" => q.name}) } }
      end
    end

    private def processed(text : Text) : Nil
      text.family("joobqui_jobs_processed_total", "counter", "Jobs processed since the counters were created, per queue.") do
        @processed.call.each { |queue, count| text.sample("joobqui_jobs_processed_total", count, {"queue" => queue}) }
      end
    end

    # JoobQ keeps the run times of jobs as counts per bucket; the buckets here are those, made cumulative. The sum
    # of the durations is not recorded, so there is no `_sum`; `histogram_quantile` and bucket rates work without it.
    private def latency(text : Text) : Nil
      bounds = (0..JoobQ::Latency::LAST_BUCKET).map { |i| sprintf("%.6g", JoobQ::Latency.upper_seconds(i)) }
      text.family("joobqui_job_duration_seconds", "histogram", "How long jobs took to run, per queue (no sum: JoobQ does not record one).") do
        @latency.call.each do |queue, counts|
          text.histogram("joobqui_job_duration_seconds", {"queue" => queue}, bounds, counts, counts.sum)
        end
      end
    end

    private def requests(text : Text) : Nil
      series = @requests.snapshot.to_a.sort_by! { |(key, _)| key }
      text.family("joobqui_api_requests_total", "counter", "Calls to /api/v1 by method, route pattern and status class.") do
        series.each { |(key, s)| text.sample("joobqui_api_requests_total", s.count, labels(key)) }
      end
      text.family("joobqui_api_request_duration_seconds", "histogram", "Time taken by calls to /api/v1 (the live stream is not counted).") do
        bounds = Requests::BUCKETS.map(&.to_s)
        series.each { |(key, s)| text.histogram("joobqui_api_request_duration_seconds", labels(key), bounds, s.buckets, s.count, s.sum) }
      end
    end

    private def labels(key : Requests::Key) : Hash(String, String)
      {"method" => key[0], "route" => key[1], "status_class" => key[2]}
    end
  end

  # `GET /metrics` for Prometheus. It does its own authentication, like `/api/v1`: a bearer token or a signed-in
  # session with at least the viewer role; anyone else gets a bare 401 (no body to learn from). Reading only.
  class Handler
    include HTTP::Handler

    PATH = "/metrics"

    def initialize(@authenticator : Authenticator, @collector : Collector)
    end

    def call(context : HTTP::Server::Context) : Nil
      return call_next(context) unless context.request.path == PATH

      principal = @authenticator.authenticate(context)
      return refuse(context, 401) unless principal
      return refuse(context, 403) unless principal.role.at_least?(Role::Viewer)
      return refuse(context, 405) unless {"GET", "HEAD"}.includes?(context.request.method)

      context.response.headers["Cache-Control"] = "no-store"
      context.response.content_type = CONTENT_TYPE
      context.response.print(@collector.render) if context.request.method == "GET"
    rescue ex : Redis::Error
      Api::Handler::Log.error(exception: ex) { "Redis failed while collecting metrics" }
      refuse(context, 503)
    end

    private def refuse(context : HTTP::Server::Context, status : Int32) : Nil
      context.response.status_code = status
      context.response.headers["WWW-Authenticate"] = %(Bearer realm="joobqui") if status == 401
      context.response.headers["Allow"] = "GET, HEAD" if status == 405
    end
  end
end
