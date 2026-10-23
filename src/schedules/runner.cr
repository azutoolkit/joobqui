require "log"

module JoobQUI::Schedules
  # Fires the catalog's schedules in a worker process. JoobQ's own YAML schedules only log what they would enqueue, and
  # its code-registered ones cannot be paused, so this is what makes a configured schedule actually enqueue its job,
  # and the one place that honours a pause: a paused schedule's tick is skipped (not made up on resume).
  #
  # Every worker runs one; the first to claim a tick in Redis fires it, so adding workers never doubles a job.
  class Runner
    Log = ::Log.for("joobqui.schedules")

    # How long a schedule that has no next run, or whose loop failed, waits before looking again.
    RETRY_AFTER = 30.seconds

    enum Outcome
      Fired
      Paused
      Taken
      Failed
    end

    # Ticks skipped because their schedule was paused (what a spec, or a curious operator, can watch).
    getter skipped = Atomic(Int32).new(0)

    @quit : ::Channel(Nil)?
    @fibers = [] of ::Channel(Nil)

    # Waits between attempts to enqueue a tick's job (the claim is held meanwhile).
    ENQUEUE_WAITS = [0.2.seconds, 1.second, 3.seconds]

    def initialize(@catalog : Catalog, @state : State, @store : JoobQ::RedisStore, @clock : -> Time = -> { Time.utc },
                   @enqueue_waits : Array(Time::Span) = ENQUEUE_WAITS)
    end

    # The runner for this deployment's configuration and Redis.
    def self.default : Runner
      store = JoobQ::RedisStore.instance
      new(Catalog.from_config, State.new(store.redis), store)
    end

    # One fiber per schedule that can run; the ones that cannot are logged and left to the console to show. Starting a
    # runner that is already running does nothing.
    def start : self
      return self if @quit

      begin
        @state.trim_last_runs(@catalog.all.map(&.id))
      rescue ex
        Log.warn(exception: ex) { "Could not trim old schedule runs; starting anyway" } # housekeeping must not stop the schedules
      end
      quit = @quit = ::Channel(Nil).new
      @catalog.all.each do |definition|
        if problem = @catalog.problem(definition)
          Log.warn { "Schedule #{definition.id} (#{definition.name}) is not running: #{problem}" }
          next
        end
        done = ::Channel(Nil).new
        @fibers << done
        spawn(name: "schedule-#{definition.id}") do
          run_forever(definition, quit)
        ensure
          done.close
        end
      end
      self
    end

    # Wakes every fiber from its wait and returns once they have all ended. A fiber in the middle of a tick finishes it.
    def stop : Nil
      quit = @quit || return
      quit.close
      @fibers.each(&.receive?)
      @fibers.clear
      @quit = nil
    end

    # Fires one tick: nothing if the schedule is paused or another process took the tick, otherwise one job. A tick
    # whose job could not be enqueued is given back, so another worker can try it.
    def fire(definition : Definition, tick : Time) : Outcome
      if @state.paused?(definition.id)
        Log.debug { "Schedule #{definition.id} is paused; skipped the #{tick.to_rfc3339} run" }
        @skipped.add(1)
        return Outcome::Paused
      end
      return Outcome::Taken unless @state.claim(definition.id, tick)

      job = enqueue(definition) || begin
        release(definition, tick) # only now, so no other worker can fire a tick this one may still have queued
        return Outcome::Failed
      end

      begin
        @state.record_run(definition.id, job.jid.to_s, "schedule")
      rescue ex
        Log.warn(exception: ex) { "Schedule #{definition.id} enqueued #{job.jid} but could not record the run" }
      end
      Outcome::Fired
    end

    # Tries a few times, keeping the claim; nil when it gave up.
    private def enqueue(definition : Definition) : JoobQ::Job?
      attempt = 0
      loop do
        return Enqueuer.new(@store).enqueue(definition)
      rescue ex
        Log.error(exception: ex) { "Schedule #{definition.id} failed to enqueue #{definition.name} (attempt #{attempt + 1})" }
        wait = @enqueue_waits[attempt]? || return
        attempt += 1
        if quit = @quit
          return if nap(wait, quit)
        else
          sleep wait
        end
      end
    end

    private def release(definition : Definition, tick : Time) : Nil
      @state.release(definition.id, tick)
    rescue ex
      Log.warn(exception: ex) { "Schedule #{definition.id} could not give back its #{tick.to_rfc3339} tick" }
    end

    # Never ends on its own: whatever goes wrong is logged and tried again later.
    private def run_forever(definition : Definition, quit : ::Channel(Nil)) : Nil
      loop do
        now = @clock.call
        tick = definition.next_runs(now, 1).first?
        unless tick
          Log.error { "Schedule #{definition.id} has no next run; looking again in #{RETRY_AFTER.total_seconds.to_i}s" }
          break if nap(RETRY_AFTER, quit)
          next
        end

        wait = tick - now
        break if wait > Time::Span.zero && nap(wait, quit)
        # Woken early (a clock step or a coarse timer): wait again for the same tick rather than firing it early.
        next if @clock.call < tick

        fire(definition, tick)
      rescue ex
        Log.error(exception: ex) { "Schedule #{definition.id} loop failed; retrying in 5s" }
        break if nap(5.seconds, quit)
      end
    end

    # Waits, and says whether the runner was stopped meanwhile.
    private def nap(span : Time::Span, quit : ::Channel(Nil)) : Bool
      select
      when quit.receive?
        true
      when timeout(span)
        false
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
