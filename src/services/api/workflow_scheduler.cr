module JoobQUI::Api
  # Fires workflow schedules from inside the API server (`JOOBQUI_WORKFLOW_SCHEDULER=true`), for a deployment that runs
  # no JoobQ Pro `Worker` of its own. It is the engine's own `Scheduler`: a lease in Redis makes one process the leader
  # at a time, and every fire time is claimed atomically and has a run id derived from it, so running one here as well
  # as in a worker (or in several API instances) starts nothing twice.
  class WorkflowScheduler
    EVERY = 1.second

    def initialize(schedules : JoobQPro::Workflows::Schedules)
      @scheduler = JoobQPro::Workflows::Scheduler.new(schedules)
      @loop = JoobQ::BackgroundLoop.new("api-workflow-scheduler")
    end

    # Starts the loop (a no-op when it runs); an iteration that fails is logged by the loop and tried again.
    def start : self
      scheduler = @scheduler
      @loop.start { scheduler.tick > 0 ? 0.seconds : EVERY }
      self
    end

    # Stops the loop and gives the lease up, so another process fires the next schedule at once.
    def stop : Nil
      @loop.stop
      @scheduler.resign
    rescue ex : ::Redis::Error
      Handler::Log.warn { "Could not give up the workflow scheduler lease (it expires by itself): #{Api.clean(ex.message.to_s, 200)}" }
    end

    def running? : Bool
      @loop.running?
    end
  end
end
