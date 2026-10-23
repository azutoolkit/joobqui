module JoobQUI::Api::Resources
  # Workflow runs: list, detail, history, and the operator controls.
  class Workflows
    include JoobQPro::Workflows

    SCAN_LIMIT =          1_000 # runs examined when filtering by name or text
    MAX_SEQ    = 10_000_000_i64 # the engine caps histories far below this

    def initialize(@client : Client, @store : Store, @presenter : WorkflowPresenter)
    end

    def routes(router : Router) : Nil
      router.get("/workflows") { |req| list(req) }
      router.post("/workflows") { |req| start(req) }
      router.get("/workflows/:id") { |req| Response.ok(@presenter.detail(describe(req.params["id"]))) }
      router.get("/workflows/:id/history") { |req| history(req) }
      router.post("/workflows/:id/signal") { |req| signal(req) }
      router.post("/workflows/:id/query") { |req| query(req) }
      router.post("/workflows/:id/terminate") { |req| end_run(req) { |id, reason| @client.terminate(id, reason || "terminated") } }
      router.post("/workflows/:id/cancel") { |req| end_run(req) { |id, reason| @client.cancel(id, reason || "cancelled") } }
      router.post("/workflows/:id/steps/:step/retry") { |req| retry_step(req) }
      router.post("/workflows/:id/redrive") { |req| redrive(req) }
    end

    private def list(req : Request) : Response
      status = req.text("status").try { |s| parse_status(s) }
      offset = Cursor.decode(req.text("cursor"))
      limit = req.int("limit", 50)
      filter = Filter.new(req.text("name"), req.text("search"))

      page = filter.none? ? indexed(status, offset, limit) : Cursor.page(offset, limit, ->(from : Int32, count : Int32) { scanned(status, filter, from, count) })
      Response.ok(page)
    end

    # Without a text filter: pages the status index directly. Whether there is more is decided by the index, not
    # by how many runs could be loaded (a run whose history expired is skipped, and must not end the list).
    private def indexed(status : WorkflowStatus?, offset : Int32, limit : Int32) : Views::Page(Views::WorkflowSummary)
      ids = @store.ids(status, offset, limit + 1)
      rows = ids.first(limit).compact_map { |id| load(id) }.map { |s| @presenter.summary(s) }
      Views::Page(Views::WorkflowSummary).new(rows, ids.size > limit ? Cursor.encode(offset + limit) : nil)
    end

    # With a name or text filter: scans the newest runs.
    private def scanned(status : WorkflowStatus?, filter : Filter, offset : Int32, count : Int32) : Array(Views::WorkflowSummary)
      matches = @store.ids(status, 0, SCAN_LIMIT).compact_map { |id| load(id) }.select { |s| filter.match?(s) }
      matches[offset, count]?.try(&.map { |s| @presenter.summary(s) }) || [] of Views::WorkflowSummary
    end

    private def start(req : Request) : Response
      name = req.string("name")
      id = req.optional_string("id") || UUID.random.to_s
      existing = load(id)
      raise Conflict.new("Run #{id.inspect} is a #{existing.name.inspect} run, not #{name.inspect}") if existing && existing.name != name

      start_run(name, req.object["input"]?, id)
      summary = @presenter.summary(describe(id))
      existing ? Response.ok(summary) : Response.created(summary)
    end

    # Starting a known id is a no-op in the engine, so a retried request is safe.
    private def start_run(name : String, input : JSON::Any?, id : String) : Nil
      @client.start(name, input, id)
    rescue ex : KeyError
      raise NotFound.new("Workflow #{name.inspect} is not registered")
    rescue ex : ArgumentError
      raise Invalid.new(ex.message || "Invalid workflow id")
    end

    private def history(req : Request) : Response
      id = req.params["id"]
      describe(id) # 404 for unknown runs
      after = req.query["after_seq"]?.try { |text| text.to_i64? || raise Invalid.new("after_seq must be a number") } || 0_i64
      raise Invalid.new("after_seq must be between 0 and #{MAX_SEQ}") unless (0_i64..MAX_SEQ).includes?(after)
      events = @client.history(id, after, req.int("limit", 200))
      # Inputs, outputs and errors travel in the events: they are masked like job payloads.
      shown = events.map { |e| HistoryEvent.new(e.type, JobPayload.redact(e.data), e.step_id, e.attempt, e.ts, e.seq) }
      Response.ok(Views::Items(HistoryEvent).new(shown))
    end

    private def signal(req : Request) : Response
      id = req.params["id"]
      describe(id)
      delivered = @client.signal(id, req.string("name"), req.object["payload"]?)
      delivered ? Response.no_content : raise Conflict.new("Workflow has already finished")
    end

    private def query(req : Request) : Response
      state = describe(req.params["id"])
      result = begin
        Query.run(@presenter.definition(state), state, req.string("name"))
      rescue ex : KeyError
        raise NotFound.new(ex.message || "Unknown query")
      end
      Response.ok({result: result})
    end

    private def end_run(req : Request, & : String, String? -> Bool) : Response
      id = req.params["id"]
      describe(id)
      yield(id, req.optional_string("reason")) ? Response.no_content : raise Conflict.new("Workflow has already finished")
    end

    private def retry_step(req : Request) : Response
      id, step = req.params["id"], req.params["step"]
      state = describe(id)
      known = @presenter.definition(state).try(&.steps.any? { |s| s.id == step }) || state.steps.has_key?(step)
      raise NotFound.new("Workflow #{id.inspect} has no step #{step.inspect}") unless known

      @client.retry_step(id, step) ? Response.no_content : raise Conflict.new("Only a failed activity of a running workflow can be retried")
    end

    private def redrive(req : Request) : Response
      original = describe(req.params["id"])
      unless original.closed? && !original.status.completed?
        raise Conflict.new("Only a failed, terminated, cancelled or timed-out run can be re-driven")
      end

      # One re-drive per run: asking again (a double click, a second operator) returns the same new run.
      fresh = "#{original.workflow_id}-redrive"
      again = !load(fresh).nil?
      start_run(original.name, original.input, fresh)
      summary = @presenter.summary(describe(fresh))
      again ? Response.ok(summary) : Response.created(summary)
    end

    private def describe(id : String) : State
      @client.describe(id)
    rescue WorkflowNotFound
      raise NotFound.new("Workflow #{id.inspect} does not exist")
    end

    private def load(id : String) : State?
      @store.load(id).try(&.first)
    end

    private def parse_status(text : String) : WorkflowStatus
      WorkflowStatus.parse?(text) || raise Invalid.new("Unknown status #{text.inspect}")
    end

    # Name (exact) and text (substring of id or name) filters.
    private struct Filter
      def initialize(@name : String?, @search : String?)
      end

      def none? : Bool
        @name.nil? && @search.nil?
      end

      def match?(state : State) : Bool
        return false if @name && state.name != @name

        @search.nil? || "#{state.workflow_id} #{state.name}".downcase.includes?(@search.not_nil!.downcase)
      end
    end
  end
end
