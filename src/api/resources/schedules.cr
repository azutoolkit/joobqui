module JoobQUI::Api::Resources
  # The configured schedules (recurring and cron jobs): list, pause and resume, and run one now. A pause is stored in
  # Redis and honoured by the workers' schedule runner, which skips a paused schedule's ticks.
  class Schedules
    def initialize(@catalog : JoobQUI::Schedules::Catalog, @state : JoobQUI::Schedules::State, @store : JoobQ::RedisStore,
                   @presenter : SchedulePresenter)
    end

    def routes(router : Router) : Nil
      router.get("/schedules", summary: "List the configured schedules", returns: OpenApi.of(Views::Items(Views::Schedule))) { |_| Response.ok(Views::Items(Views::Schedule).new(@presenter.all)) }
      router.get("/schedules/:id", summary: "Show one schedule", returns: OpenApi.of(Views::Schedule)) { |req| Response.ok(@presenter.one(known(req))) }
      router.post("/schedules/:id/pause", summary: "Pause a schedule", returns: OpenApi.of(Views::Schedule)) { |req| pause(req) }
      router.post("/schedules/:id/resume", summary: "Resume a paused schedule", returns: OpenApi.of(Views::Schedule)) { |req| resume(req) }
      router.post("/schedules/:id/run", summary: "Enqueue one run of a schedule now", errors: [429]) { |req| run(req) }
    end

    private def known(req : Request) : JoobQUI::Schedules::Definition
      id = req.params["id"]
      @catalog.find?(id) || raise NotFound.new("Schedule #{id.inspect} does not exist")
    end

    private def pause(req : Request) : Response
      definition = known(req)
      @state.pause(definition.id, req.principal.name)
      Response.ok(@presenter.one(definition))
    end

    private def resume(req : Request) : Response
      definition = known(req)
      @state.resume(definition.id)
      Response.ok(@presenter.one(definition))
    end

    # Enqueues one job now, even while the schedule is paused (an operator asked for exactly this one). Limited per
    # schedule and per caller, so a script cannot flood a queue through it.
    private def run(req : Request) : Response
      definition = known(req)
      if problem = @catalog.problem(definition)
        raise Invalid.new("This schedule cannot run: #{problem}")
      end
      if wait = @state.run_now_wait(definition.id, req.principal.name)
        raise TooManyRequests.new(wait)
      end

      job = JoobQUI::Schedules::Enqueuer.new(@store).enqueue(definition)
      begin
        @state.record_run(definition.id, job.jid.to_s, "manual", req.principal.name)
      rescue ex : ::Redis::Error
        Handler::Log.warn(exception: ex) { "Schedule #{definition.id} enqueued #{job.jid} but could not record the run" } # the job is queued: say so
      end
      Response.new(202, {job_id: job.jid.to_s, queue: job.queue, schedule: @presenter.one(definition)}.to_json)
    rescue ex : ArgumentError
      raise Invalid.new(ex.message.to_s)
    end
  end
end
