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

    def self.steps(stop_api : -> Nil, budget : Time::Span = BUDGET) : Array(Step)
      deadline = Time.instant + budget
      left = -> { {deadline - Time.instant, 1.second}.max }
      # The leases go last: while the workflow workers and JoobQ finish (and put back running jobs), no other instance
      # takes over the alert and retention work.
      [
        {name: "api", run: -> { stop_api.call; true }},
        {name: "workflows", run: -> { JoobQPro.shutdown(left.call) }},
        {name: "queues", run: -> { JoobQ.shutdown(left.call) }},
        {name: "leases", run: -> { Leaders.stop_all; true }},
      ] of Step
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
