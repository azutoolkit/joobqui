module JoobQUI::Api::Resources
  # Queue list and the operator controls: pause, resume, clear, concurrency.
  class Queues
    MAX_CONCURRENCY = 1_000

    def initialize(@store : JoobQ::RedisStore, @catalog : QueueCatalog, @dead : JoobQ::DeadLetterQueue,
                   @workers : -> Array(JoobQ::WorkerInfo), @throughput : Api::Telemetry::Sampler)
    end

    def routes(router : Router) : Nil
      router.get("/queues", summary: "List the queues with their sizes and workers", returns: OpenApi.of(Views::Items(Views::Queue))) { |_| Response.ok(Views::Items(Views::Queue).new(list)) }
      router.post("/queues/:name/pause", summary: "Pause a queue: workers stop taking its jobs", status: 204) { |req| set_paused(req.params["name"], true) }
      router.post("/queues/:name/resume", summary: "Resume a paused queue", status: 204) { |req| set_paused(req.params["name"], false) }
      router.post("/queues/:name/clear", summary: "Delete every waiting job of a queue", status: 204) { |req| clear(req) }
      router.put("/queues/:name/concurrency", summary: "Ask the workers for a different concurrency on a queue", status: 204,
        body: OpenApi.object({"concurrency" => {type: "integer", minimum: 1, maximum: MAX_CONCURRENCY}}, required: ["concurrency"])) { |req| resize(req.params["name"], req) }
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

    private def set_paused(name : String, paused : Bool) : Response
      known!(name)
      @store.set_paused(name, paused)
      JoobQ::Events.emit(paused ? "queue.paused" : "queue.resumed") { {queue: name} }
      Response.no_content
    end

    private def clear(req : Request) : Response
      name = req.params["name"]
      known!(name)
      note = req.audit("queue.clear", "queue #{Api.clean(name, 80)}")
      waiting = @store.queue_size(name)
      @store.clear_queue(name)
      note.detail = "#{waiting} waiting job#{"s" unless waiting == 1} deleted (as counted just before)"
      Response.no_content
    end

    private def resize(name : String, req : Request) : Response
      known!(name)
      wanted = req.object["concurrency"]?.try(&.as_i64?) || raise Invalid.new("concurrency must be a whole number")
      raise Invalid.new("concurrency must be between 1 and #{MAX_CONCURRENCY}") unless (1_i64..MAX_CONCURRENCY.to_i64).includes?(wanted)

      count = wanted.to_i

      @store.set_concurrency(name, count)
      JoobQ::Events.emit("queue.resized") { {queue: name, concurrency: count} }
      Response.no_content
    end

    private def known!(name : String) : Nil
      raise NotFound.new("Queue #{name.inspect} does not exist") unless @catalog.includes?(name)
    end
  end
end
