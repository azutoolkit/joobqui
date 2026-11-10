module JoobQUI
  # What runs after the server has stopped (SIGINT or SIGTERM), in order: the API's background work, the workflow workers
  # and metrics loops (`JoobQPro.shutdown`: resigns the scheduler lease), JoobQ's schedulers and queues (`JoobQ.shutdown`:
  # waits for jobs that are running, puts back those still running at its deadline), then the leader leases. A failing or timed-out step is logged and the next one still runs; the result says whether all went well.
  module Shutdown
    Log = ::Log.for("joobqui.shutdown")

    alias Step = NamedTuple(name: String, run: -> Bool)

    # One budget for the two library calls, so the whole sequence stays under the platform's stop timeout (`kill_timeout`
    # in fly.toml is 25 s): each gets what is left of it, at least a second.
    BUDGET = 20.seconds

    def self.steps(stop_api : -> Nil, budget : Time::Span = BUDGET, first : String = "api") : Array(Step)
      deadline = Time.instant + budget
      left = -> { {deadline - Time.instant, 1.second}.max }
      # The leases go last: while the workflow workers and JoobQ finish (and put back running jobs), no other instance
      # takes over the alert and retention work.
      [
        {name: first, run: -> { stop_api.call; true }},
        {name: "workflows", run: -> { JoobQPro.shutdown(left.call) }},
        {name: "queues", run: -> { JoobQ.shutdown(left.call) }},
        {name: "leases", run: -> { Leaders.stop_all; true }},
      ] of Step
    end

    # What stops a `--worker` process's work, in the documented order: the schedules, then `JoobQPro.shutdown`, then
    # `JoobQ.shutdown`, then the leases, as a termination signal would.
    def self.worker_steps(budget : Time::Span = BUDGET) : Array(Step)
      steps(-> { JoobQUI::Schedules::Runner.running.try(&.stop) }, budget, first: "schedules")
    end

    # Runs *steps* (the worker's, by default). True when every step finished.
    def self.drain_worker(budget : Time::Span = BUDGET, steps : Array(Step) = worker_steps(budget)) : Bool
      run(steps)
    end

    # A worker that joined by token follows its server's bundle: a new licence or Pro key is applied in place; any
    # other change drains the worker and starts it again with its original environment (`Settings::Restart.exec!`); a
    # refused token drains it and exits 1.
    def self.follow_join(join : Bootstrap::Join, drain : -> Bool = -> { drain_worker },
                         restart : -> Nil = -> { Settings::Restart.exec! },
                         stop : -> Nil = -> { exit 1 }, every : Time::Span = Bootstrap::Join::REFRESH) : Nil
      join.follow(
        on_pro: ->(bundle : Bootstrap::Join::Bundle) {
          Licensing::ProKeyBinding.join(bundle.licence, bundle.pro)
          Licensing::ProKeyBinding.apply!
          Pro.start_metrics
          nil
        },
        on_restart: -> { drain.call; restart.call; nil },
        on_revoked: -> { drain.call; stop.call; nil }, every: every)
    end

    # Runs every step, even after one failed. True when each step reported success.
    def self.run(steps : Array(Step)) : Bool
      steps.map do |step|
        begin
          ok = step[:run].call
          Log.warn { "shutdown step #{step[:name]} did not finish in time or failed" } unless ok
          ok
        rescue ex
          Log.error(exception: ex) { "shutdown step #{step[:name]} raised" }
          false
        end
      end.all?
    end
  end
end
