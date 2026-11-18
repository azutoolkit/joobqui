module JoobQUI::Handlers
  # Liveness (`/healthz`) and readiness (`/readyz`) probes for orchestrators. Liveness says the process answers;
  # readiness runs each dependency check concurrently, each bounded by the timeout, and caches the verdict for the ttl
  # so concurrent probes share one run. They expose nothing but ok/fail per dependency: no errors, versions or hosts.
  #
  # Keep the timeout below the load balancer's probe timeout: concurrent `/readyz` requests wait on the single-flight
  # run for up to that long. A check past the deadline is abandoned, not cancelled; while it still runs, later passes
  # report it as failed without starting it again, so a hanging check holds at most one fiber (and one connection).
  class Probes
    include HTTP::Handler

    PATHS   = {"/healthz", "/readyz"}
    METHODS = {"GET", "HEAD"}
    OK      = %({"status":"ok"})
    REFUSED = %({"error":{"code":"method_not_allowed","message":"Use GET or HEAD."}})

    @verdict : Hash(String, Bool)?
    @checked_at : Time::Instant?

    def initialize(@checks : Hash(String, Proc(Bool)), @ttl : Time::Span = 1.second, @timeout : Time::Span = 500.milliseconds)
      @lock = Sync::Mutex.new
      @in_flight = Sync::Mutex.new
      @running = Set(String).new
    end

    # The checks the server runs: JoobQ's Redis answers PONG, PostgreSQL answers with the migrations applied.
    def self.default : Probes
      new({"redis" => -> { redis_check }, "database" => -> { database_check }})
    end

    def self.redis_check : Bool
      JoobQ::RedisStore.instance.redis.ping == "PONG"
    rescue
      false
    end

    def self.database_check : Bool
      JOOBQ_DB.with_connection do |connection|
        # Migrations.ready? queries the same connection; SELECT 1 stays because the readiness criteria name it.
        connection.scalar("SELECT 1")
        JoobQUI::Migrations.ready?(connection)
      end
    rescue
      false
    end

    def call(context : HTTP::Server::Context) : Nil
      path = context.request.path
      return call_next(context) unless PATHS.includes?(path)

      response = context.response
      response.headers["Cache-Control"] = "no-store"
      unless METHODS.includes?(context.request.method)
        response.headers["Allow"] = "GET, HEAD"
        response.status_code = 405
        response.content_type = "application/json"
        response.print(REFUSED)
        return
      end

      ready = path == "/readyz" ? verdict : nil
      healthy = ready.nil? || ready.values.all?
      response.status_code = healthy ? 200 : 503
      response.content_type = "application/json"
      return if context.request.method == "HEAD"
      response.print(healthy ? OK : {status: "unavailable", checks: ready.try(&.transform_values { |up| up ? "ok" : "fail" })}.to_json)
    end

    private def verdict : Hash(String, Bool)
      @lock.synchronize do
        cached, at = @verdict, @checked_at
        return cached if cached && at && Time.instant - at < @ttl
        run_checks.tap do |fresh|
          @verdict = fresh
          @checked_at = Time.instant
        end
      end
    end

    private def run_checks : Hash(String, Bool)
      results = @checks.map do |name, check|
        {name, start(name, check)}
      end.to_h
      deadline = Time.instant + @timeout
      results.transform_values do |done|
        next false unless done
        select
        when up = done.receive then up
        when timeout((deadline - Time.instant).clamp(Time::Span.zero, @timeout)) then false
        end
      end
    end

    # Starts the check in its own fiber, or returns nil while an earlier run of it has not finished.
    private def start(name : String, check : Proc(Bool)) : ::Channel(Bool)?
      return unless @in_flight.synchronize { @running.add?(name) }
      ::Channel(Bool).new(1).tap do |done|
        spawn do
          up = passes?(check)
          # Cleared before the verdict is sent: a pass that gets the answer may start the next one at once, and it must
          # not find this check still marked as running.
          @in_flight.synchronize { @running.delete(name) }
          done.send(up)
        ensure
          @in_flight.synchronize { @running.delete(name) }
        end
      end
    end

    private def passes?(check : Proc(Bool)) : Bool
      check.call
    rescue
      false
    end
  end
end
