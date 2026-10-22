module JoobQUI::Api::Resources
  # The dead-letter set: paged list and atomic bulk re-drive / purge.
  class DeadLetters
    MAX_BULK = 500

    def initialize(@dead : JoobQ::DeadLetterQueue, @catalog : QueueCatalog)
    end

    def routes(router : Router) : Nil
      router.get("/dlq") { |req| list(req) }
      router.post("/dlq/redrive") { |req| Response.ok(@dead.redrive(jids(req))) }
      router.post("/dlq/purge") { |req| purge(req) }
    end

    private def list(req : Request) : Response
      queue = req.text("queue")
      raise NotFound.new("Queue #{queue.inspect} does not exist") if queue && !@catalog.includes?(queue)

      page = Cursor.page(Cursor.decode(req.text("cursor")), req.int("limit", 50),
        ->(offset : Int32, count : Int32) { @dead.page(offset, count, queue).map { |e| Views::DeadLetter.from(e) } })
      Response.ok(page)
    end

    # `{jids: [...]}` removes those entries; `{all: true, queue: name|null}` removes everything matching.
    private def purge(req : Request) : Response
      body = req.object
      return Response.ok(@dead.purge(jids(req))) unless body["all"]?.try(&.as_bool?)

      queue = body["queue"]?.try { |q| q.raw.nil? ? nil : (q.as_s? || raise Invalid.new("queue must be a string or null")) }
      raise NotFound.new("Queue #{queue.inspect} does not exist") if queue && !@catalog.includes?(queue)

      removed = @dead.purge_all(queue)
      Response.ok(JoobQ::DeadLetterQueue::Outcome.new(removed))
    end

    private def jids(req : Request) : Array(String)
      raw = req.object["jids"]?.try(&.as_a?) || raise Invalid.new("jids must be a list")
      raise Invalid.new("jids must not be empty") if raw.empty?
      raise Invalid.new("at most #{MAX_BULK} jids per call") if raw.size > MAX_BULK

      raw.map { |j| j.as_s? || raise Invalid.new("jids must be strings") }
    end
  end
end
