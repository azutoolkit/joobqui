module JoobQUI::Schedules
  # Fires the catalog's schedules in a worker process. JoobQ's code-registered schedules cannot be paused, and since
  # JoobQ 0.8.2 its YAML ones fire in `JoobQ.forge` by themselves (a different claim, no pause), so this is the one place
  # that honours a pause: a paused schedule's tick is skipped (not made up on resume). A worker therefore turns JoobQ's
  # own YAML firing off (`take_over_yaml_schedules!`), or every configured schedule would enqueue its job twice.
  #
  # Every worker runs one; the first to claim a tick in Redis fires it, so adding workers never doubles a job.
  class Runner
    Log = ::Log.for("joobqui.schedules")

    # The worker cannot start with a setup that would run every configured schedule twice.
    class ConfigurationError < Exception
    end

    # Turns off JoobQ's own firing of the YAML `schedulers:` entries (JoobQ 0.8.2 `fire_yaml_schedulers`): this runner
    # fires them. Call it after JoobQ's configuration is read (it is reset and read again at start) and before
    # `JoobQ.forge`. JOOBQ_FIRE_YAML_SCHEDULERS=true beats the setting in JoobQ, so the worker refuses to start with it
    # (the schedules would run twice, and JoobQ's own check of the entries could stop `forge`).
    def self.take_over_yaml_schedules! : Nil
      JoobQ.config.fire_yaml_schedulers = false
      return unless JoobQ.config.fire_yaml_schedulers?

      raise ConfigurationError.new("JOOBQ_FIRE_YAML_SCHEDULERS is on: JoobQ would fire the YAML schedules too, so every configured schedule would run twice. Unset it (a worker's schedules are fired by JoobQUI).")
    end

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
    @running_ids = Set(String).new
    @lock = Sync::Mutex.new

    # Waits between attempts to enqueue a tick's job (the claim is held meanwhile).
    ENQUEUE_WAITS = [0.2.seconds, 1.second, 3.seconds]
    # How often the runner looks for code-declared SDK schedules registered since it started, so a new one fires
    # without a restart. 0 disables it (specs with a fixed catalog).
    RECONCILE_EVERY = 15.seconds

    def initialize(@catalog : Catalog, @state : State, @store : JoobQ::RedisStore, @clock : -> Time = -> { Time.utc },
                   @enqueue_waits : Array(Time::Span) = ENQUEUE_WAITS, @reconcile_every : Time::Span = RECONCILE_EVERY)
    end

    # The runner for this deployment's configuration and Redis (including code-declared SDK schedules).
    def self.default : Runner
      store = JoobQ::RedisStore.instance
      new(Catalog.from_config(dynamic: SdkStore.new(store.redis)), State.new(store.redis), store)
    end

    # The runner this process started last, so a drain stops the one that is running (`default` builds a new one).
    class_property running : Runner?

    # One fiber per schedule that can run; the ones that cannot are logged and left to the console to show. Starting a
    # runner that is already running does nothing.
    def start : self
      return self if @quit
      Runner.running = self

      begin
        @state.trim_last_runs(@catalog.all.map(&.id))
      rescue ex
        Log.warn(exception: ex) { "Could not trim old schedule runs; starting anyway" } # housekeeping must not stop the schedules
      end
      quit = @quit = ::Channel(Nil).new
      @catalog.all.each { |definition| spawn_schedule(definition, quit) }
      spawn(name: "schedule-reconcile") { reconcile_forever(quit) } if @reconcile_every > Time::Span.zero
      self
    end

    # Spawns one schedule's loop, unless it cannot run or is already running. Guarded, so the reconcile fiber and the
    # initial start never start the same schedule twice.
    private def spawn_schedule(definition : Definition, quit : ::Channel(Nil)) : Nil
      if problem = @catalog.problem(definition)
        Log.warn { "Schedule #{definition.id} (#{definition.name}) is not running: #{problem}" }
        return
      end
      done = @lock.synchronize do
        next nil unless @running_ids.add?(definition.id)
        channel = ::Channel(Nil).new
        @fibers << channel
        channel
      end
      return unless done

      spawn(name: "schedule-#{definition.id}") do
        run_forever(definition, quit)
      ensure
        done.close
        @lock.synchronize { @running_ids.delete(definition.id) }
      end
    end

    # Looks for schedules registered since the runner started (code-declared SDK schedules), and starts their loops.
    # A schedule that is no longer in the catalog ends its own loop before its next tick (`run_forever`).
    private def reconcile_forever(quit : ::Channel(Nil)) : Nil
      loop do
        break if nap(@reconcile_every, quit)
        begin
          @catalog.refresh.each { |definition| spawn_schedule(definition, quit) }
        rescue ex
          Log.warn(exception: ex) { "Could not reconcile code-declared schedules; will look again later" }
        end
      end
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

      result = enqueue(definition) || begin
        release(definition, tick) # only now, so no other worker can fire a tick this one may still have queued
        return Outcome::Failed
      end

      begin
        @state.record_run(definition.id, result.jid, "schedule")
      rescue ex
        Log.warn(exception: ex) { "Schedule #{definition.id} enqueued #{result.jid} but could not record the run" }
      end
      Outcome::Fired
    end

    # Tries a few times, keeping the claim; nil when it gave up.
    private def enqueue(definition : Definition) : Enqueuer::Enqueued?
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

        # Registered again with another cron, payload or queue, a code-declared schedule has a new id and a loop of its
        # own: the old one ends here, or both would fire and nobody could pause the old one (it is in no catalog).
        unless @catalog.find?(definition.id)
          Log.info { "Schedule #{definition.id} is no longer declared; its loop ends" }
          break
        end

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

  # Builds a schedule's job and puts it on its queue. For a compiled-in Crystal job it builds the class through
  # `JobTypes` and enqueues it with JoobQ; for an SDK schedule it writes an SDK job document through `SdkJobWriter`
  # (the same path `POST /sdk/jobs` takes), so any SDK worker on the queue claims it.
  class Enqueuer
    # The small result the runner and the "run now" route report: the job id and the queue it landed on.
    record Enqueued, jid : String, queue : String

    def initialize(@store : JoobQ::RedisStore)
    end

    def enqueue(definition : Definition) : Enqueued
      if spec = definition.sdk
        enqueue_sdk(definition, spec)
      else
        job = JobTypes.build(definition.job_class, definition.args)
        @store.enqueue(job)
        Enqueued.new(job.jid.to_s, job.queue)
      end
    end

    private def enqueue_sdk(definition : Definition, spec : Definition::SdkSpec) : Enqueued
      jid = UUID.random.to_s
      req = JoobQUI::Api::Endpoints::Sdk::EnqueueJobRequest.new(
        queue: spec.queue, job_type: spec.job_type, payload: spec.payload, jid: jid,
        max_retries: spec.max_retries, encrypt_fields: spec.encrypt_fields, unique_key: spec.unique_key)
      # A fresh notifier publishes `joobqui:sdk:notify:<queue>` so waiting SDK polls in any process wake at once; it
      # starts no listener, so it is cheap to build per enqueue. (Push-delivery workers pick a scheduled job up on
      # their next poll, as they do a promoted delayed job: the runner does not call the gateway's push dispatch.)
      notifier = JoobQUI::Api::SdkNotify.new(@store.redis, -> { JoobQUI::RedisConfig.current.client })
      written = JoobQUI::Api::SdkJobWriter.new(@store.redis, notifier).store_jobs([{req, jid}])
      view = written.views.first
      Enqueued.new(view.jid, view.queue)
    end
  end
end
