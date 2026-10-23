require "log"

module JoobQUI::Schedules
  # Fires the catalog's schedules in a worker process. JoobQ's own YAML schedules only log what they would enqueue, and
  # its code-registered ones cannot be paused, so this is what makes a configured schedule actually enqueue its job,
  # and the one place that honours a pause: a paused schedule's tick is skipped (not made up on resume).
  #
  # Every worker runs one; the first to claim a tick in Redis fires it, so adding workers never doubles a job.
  class Runner
    Log = ::Log.for("joobqui.schedules")

    enum Outcome
      Fired
      Paused
      Taken
      Failed
    end

    def initialize(@catalog : Catalog, @state : State, @store : JoobQ::RedisStore, @clock : -> Time = -> { Time.utc })
    end

    # The runner for this deployment's configuration and Redis.
    def self.default : Runner
      store = JoobQ::RedisStore.instance
      new(Catalog.from_config, State.new(store.redis), store)
    end

    # One fiber per schedule that can run; the ones that cannot are logged and left to the console to show.
    def start : self
      @catalog.all.each do |definition|
        if problem = definition.problem
          Log.warn { "Schedule #{definition.id} (#{definition.name}) is not running: #{problem}" }
          next
        end
        spawn(name: "schedule-#{definition.id}") { run_forever(definition) }
      end
      self
    end

    # Fires one tick: nothing if the schedule is paused or another process took the tick, otherwise one job.
    def fire(definition : Definition, tick : Time) : Outcome
      if @state.paused?(definition.id)
        Log.info { "Schedule #{definition.id} is paused; skipped the #{tick.to_rfc3339} run" }
        return Outcome::Paused
      end
      return Outcome::Taken unless @state.claim(definition.id, tick)

      job = Enqueuer.new(@store).enqueue(definition)
      @state.record_run(definition.id, job.jid.to_s, "schedule")
      Outcome::Fired
    rescue ex
      Log.error(exception: ex) { "Schedule #{definition.id} failed to enqueue #{definition.name}" }
      Outcome::Failed
    end

    private def run_forever(definition : Definition) : Nil
      loop do
        now = @clock.call
        tick = definition.next_runs(now, 1).first? || return
        wait = tick - now
        sleep wait if wait > Time::Span.zero
        # Woken early (a clock step or a coarse timer): wait again for the same tick rather than firing it early.
        next if @clock.call < tick

        fire(definition, tick)
      rescue ex
        Log.error(exception: ex) { "Schedule #{definition.id} loop failed" }
        sleep 5.seconds
      end
    end
  end

  # Builds a schedule's job and puts it on its queue.
  class Enqueuer
    def initialize(@store : JoobQ::RedisStore)
    end

    def enqueue(definition : Definition) : JoobQ::Job
      job = JobTypes.build(definition.job_class, definition.args)
      @store.enqueue(job)
      job
    end
  end
end
