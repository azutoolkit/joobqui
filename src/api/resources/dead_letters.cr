module JoobQUI::Api::Resources
  # The dead-letter set: paged list and atomic bulk re-drive / purge.
  class DeadLetters
    MAX_BULK = 500

    def initialize(@dead : JoobQ::DeadLetterQueue, @catalog : QueueCatalog)
    end

    def routes(router : Router) : Nil
      router.get("/dlq", summary: "Page through the dead letters, newest first", returns: OpenApi.of(Views::Page(Views::DeadLetter)),
        query: {"queue" => "Only this queue's dead letters", "cursor" => "From the previous page's next_cursor", "limit" => "Page size"}) { |req| list(req) }
      router.post("/dlq/redrive", summary: "Re-drive dead letters back onto their queues", returns: OpenApi.of(JoobQ::DeadLetterQueue::Outcome),
        body: OpenApi.object({"jids" => {type: "array", items: {type: "string"}, minItems: 1, maxItems: MAX_BULK}}, required: ["jids"])) { |req| redrive(req) }
      router.post("/dlq/purge", summary: "Delete dead letters by jid, or all of them (optionally one queue's)", returns: OpenApi.of(JoobQ::DeadLetterQueue::Outcome),
        body: OpenApi.object({"jids"  => {type: "array", items: {type: "string"}, maxItems: MAX_BULK},
                              "all"   => {type: "boolean", description: "Purge everything matching instead of listed jids"},
                              "queue" => {type: ["string", "null"]}})) { |req| purge(req) }
    end

    private def list(req : Request) : Response
      queue = req.text("queue")
      raise NotFound.new("Queue #{queue.inspect} does not exist") if queue && !@catalog.includes?(queue)

      page = Cursor.page(Cursor.decode(req.text("cursor")), req.int("limit", 50),
        ->(offset : Int32, count : Int32) { @dead.page(offset, count, queue).map { |e| Views::DeadLetter.from(e) } })
      Response.ok(page)
    end

    private def redrive(req : Request) : Response
      list = jids(req)
      note = req.audit("dlq.redrive", "dlq", "#{list.size} jid#{"s" unless list.size == 1}")
      outcome = @dead.redrive(list)
      note.detail = "#{list.size} jid#{"s" unless list.size == 1}, #{outcome.succeeded} re-driven"
      Response.ok(outcome)
    end

    # `{jids: [...]}` removes those entries; `{all: true, queue: name|null}` removes everything matching.
    private def purge(req : Request) : Response
      body = req.object
      unless body["all"]?.try(&.as_bool?)
        list = jids(req)
        note = req.audit("dlq.purge", "dlq", "#{list.size} jid#{"s" unless list.size == 1}")
        outcome = @dead.purge(list)
        note.detail = "#{list.size} jid#{"s" unless list.size == 1}, #{outcome.succeeded} removed"
        return Response.ok(outcome)
      end

      queue = body["queue"]?.try { |q| q.raw.nil? ? nil : (q.as_s? || raise Invalid.new("queue must be a string or null")) }
      raise NotFound.new("Queue #{queue.inspect} does not exist") if queue && !@catalog.includes?(queue)

      note = req.audit("dlq.purge", queue ? "queue #{Api.clean(queue, 80)}" : "dlq", "all")
      removed = @dead.purge_all(queue)
      note.detail = "all, #{removed} removed"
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
