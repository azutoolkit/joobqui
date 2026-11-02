module JoobQUI::Api::Resources
  # Queue list and the operator controls: pause, resume, clear, concurrency.
  class Queues
    MAX_CONCURRENCY = 1_000

    def initialize(@store : JoobQ::RedisStore, @catalog : QueueCatalog, @dead : JoobQ::DeadLetterQueue,
                   @workers : -> Array(JoobQ::WorkerInfo), @throughput : Api::Telemetry::Sampler)
    end

    def routes(router : Azu::Router) : Nil
      router.endpoint(Endpoints::Queues::ListEndpoint.new(self), prefix: Handler::PREFIX)
      router.post("#{Handler::PREFIX}/queues/:name/pause", Endpoints::Queues::PauseEndpoint.new(self, true), summary: "Pause a queue: workers stop taking its jobs")
      router.post("#{Handler::PREFIX}/queues/:name/resume", Endpoints::Queues::PauseEndpoint.new(self, false), summary: "Resume a paused queue")
      router.endpoint(Endpoints::Queues::ClearEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Queues::ResizeEndpoint.new(self), prefix: Handler::PREFIX)
    end

    def list(limit : Int32? = nil) : Array(Views::Queue)
      workers = @workers.call
      names = @catalog.names
      (limit ? names.first(limit) : names).map { |name| view(name, workers) }
    end

    private def view(name : String, workers : Array(JoobQ::WorkerInfo)) : Views::Queue
      config = @catalog.config(name)
      serving = workers.select(&.queues.includes?(name))
      concurrency = override(name, serving) || config.try(&.workers) || serving.sum(&.concurrency)
      Views::Queue.new(name, @store.queue_size(name), @store.processing_queue_size(name), @dead.count(name),
        serving.sum(&.concurrency), serving.sum(&.fibers_active), concurrency, @store.paused?(name),
        config.try(&.throttle), @throughput.rate(name))
    end

    # What an operator asked for, as long as some worker would still follow it: a worker applies a request only
    # if it was made after the worker started, so one older than every worker (a redeploy since) is history.
    private def override(name : String, serving : Array(JoobQ::WorkerInfo)) : Int32?
      desired = @store.desired_concurrency(name) || return
      desired[:count] if serving.empty? || serving.any? { |worker| desired[:set_at] > worker.started_at }
    end

    def set_paused(name : String, paused : Bool) : Nil
      known!(name)
      @store.set_paused(name, paused)
      JoobQ::Events.emit(paused ? "queue.paused" : "queue.resumed") { {queue: name} }
    end

    def clear(name : String, req : Request) : Nil
      known!(name)
      note = req.audit("queue.clear", "queue #{Api.clean(name, 80)}")
      waiting = @store.queue_size(name)
      @store.clear_queue(name)
      note.detail = "#{waiting} waiting job#{"s" unless waiting == 1} deleted (as counted just before)"
    end

    def resize(name : String, count : Int32) : Nil
      known!(name)
      @store.set_concurrency(name, count)
      JoobQ::Events.emit("queue.resized") { {queue: name, concurrency: count} }
    end

    def known!(name : String) : Nil
      raise NotFound.new("Queue #{name.inspect} does not exist") unless @catalog.includes?(name)
    end
  end
end
