module JoobQUI::Api::Resources
  # The configured schedules (recurring and cron jobs): list, pause and resume, and run one now. A pause is stored in
  # Redis and honoured by the workers' schedule runner, which skips a paused schedule's ticks.
  class Schedules
    def initialize(@catalog : JoobQUI::Schedules::Catalog, @state : JoobQUI::Schedules::State, @store : JoobQ::RedisStore,
                   @presenter : SchedulePresenter)
    end

    def routes(router : Azu::Router) : Nil
      router.endpoint(Endpoints::Schedules::ListEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Schedules::ShowEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Schedules::PauseEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Schedules::ResumeEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Schedules::RunEndpoint.new(self), prefix: Handler::PREFIX)
    end

    def list : Views::Items(Views::Schedule)
      Views::Items(Views::Schedule).new(@presenter.all)
    end

    def show(id : String) : Views::Schedule
      @presenter.one(known(id))
    end

    def pause(id : String, by : String) : Views::Schedule
      definition = known(id)
      @state.pause(definition.id, by)
      @presenter.one(definition)
    end

    def resume(id : String) : Views::Schedule
      definition = known(id)
      @state.resume(definition.id)
      @presenter.one(definition)
    end

    # Enqueues one job now, even while the schedule is paused (an operator asked for exactly this one). Limited per
    # schedule and per caller, so a script cannot flood a queue through it.
    def run(id : String, by : String) : Endpoints::Schedules::RunOutcome
      definition = known(id)
      if problem = @catalog.problem(definition)
        raise Invalid.new("This schedule cannot run: #{problem}")
      end
      if wait = @state.run_now_wait(definition.id, by)
        raise TooManyRequests.new(wait)
      end

      result = JoobQUI::Schedules::Enqueuer.new(@store).enqueue(definition)
      begin
        @state.record_run(definition.id, result.jid, "manual", by)
      rescue ex : ::Redis::Error
        Handler::Log.warn(exception: ex) { "Schedule #{definition.id} enqueued #{result.jid} but could not record the run" } # the job is queued: say so
      end
      {job_id: result.jid, queue: result.queue, schedule: @presenter.one(definition)}
    rescue ex : ArgumentError
      raise Invalid.new(ex.message.to_s)
    end

    private def known(id : String) : JoobQUI::Schedules::Definition
      @catalog.find?(id) || raise NotFound.new("Schedule #{id.inspect} does not exist")
    end
  end
end
