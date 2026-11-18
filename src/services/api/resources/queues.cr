module JoobQUI::Api::Resources
  # Queue list and the operator controls: pause, resume, clear, concurrency.
  class Queues
    MAX_CONCURRENCY = 1_000

    def initialize(@store : JoobQ::RedisStore, @catalog : QueueCatalog, @dead : JoobQ::DeadLetterQueue,
                   @workers : -> Array(JoobQ::WorkerInfo), @throughput : Api::Telemetry::Sampler)
      @throttles = QueueThrottles.new(@store.redis)
    end

    def routes(router : Azu::Router) : Nil
      router.endpoint(Endpoints::Queues::ListEndpoint.new(self), prefix: Handler::PREFIX)
      router.post("#{Handler::PREFIX}/queues/:name/pause", Endpoints::Queues::PauseEndpoint.new(self, true), summary: "Pause a queue: workers stop taking its jobs")
      router.post("#{Handler::PREFIX}/queues/:name/resume", Endpoints::Queues::PauseEndpoint.new(self, false), summary: "Resume a paused queue")
      router.endpoint(Endpoints::Queues::ClearEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Queues::ResizeEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Queues::ThrottleEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Queues::UnthrottleEndpoint.new(self), prefix: Handler::PREFIX)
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
      Views::Queue.new(name, @store.queue_size(name), processing(name), @dead.count(name),
        serving.sum(&.concurrency), serving.sum(&.fibers_active), concurrency, @store.paused?(name),
        config.try(&.throttle) || @throttles.get(name), @throughput.rate(name))
    end

    # JoobQ's processing lists of the queue plus the tasks SDK workers hold (kept apart: `SdkGateway::PROCESSING_PREFIX`).
    private def processing(name : String) : Int64
      @store.processing_queue_size(name) + @store.redis.llen(SdkGateway::PROCESSING_PREFIX + name)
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

    # A throttle for a queue the JoobQ configuration does not define (a queue only SDK workers serve).
    def throttle(name : String, limit : Int32, period_ms : Int64, req : Request) : Nil
      req.audit("queue.throttle", "queue #{Api.clean(name, 80)}", "#{limit} per #{period_ms} ms")
      not_configured!(name)
      @throttles.set(name, limit, period_ms)
      JoobQ::Events.emit("queue.throttled") { {queue: name, limit: limit, period_ms: period_ms} }
    end

    def unthrottle(name : String, req : Request) : Nil
      note = req.audit("queue.unthrottle", "queue #{Api.clean(name, 80)}")
      not_configured!(name)
      note.detail = @throttles.delete(name) ? "throttle removed" : "the queue had no throttle"
      JoobQ::Events.emit("queue.unthrottled") { {queue: name} }
    end

    private def not_configured!(name : String) : Nil
      if @catalog.config(name).try(&.throttle)
        raise Conflict.new("Queue #{name.inspect} is throttled by the JoobQ configuration; change it there")
      end
    end

    def known!(name : String) : Nil
      raise NotFound.new("Queue #{name.inspect} does not exist") unless @catalog.includes?(name)
    end
  end
end
