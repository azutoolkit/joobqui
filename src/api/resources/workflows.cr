module JoobQUI::Api::Resources
  # Workflow runs: list, detail, history, and the operator controls.
  class Workflows
    include JoobQPro::Workflows

    SCAN_LIMIT =          1_000 # runs examined when filtering by name or text
    MAX_SEQ    = 10_000_000_i64 # the engine caps histories far below this

    REASON = OpenApi.object({"reason" => {type: "string"}})

    # A search by attribute reads up to the engine's candidate cap from Redis and is open to viewers: a client may do it this often.
    SEARCHES = 120

    def initialize(@client : Client, @store : Store, @presenter : WorkflowPresenter,
                   @searches : LoginThrottle = LoginThrottle.shared("workflow-search", SEARCHES, 1.minute))
      @search = WorkflowSearch.new(@client.visibility)
    end

    def routes(router : Router) : Nil
      router.get("/workflows", summary: "Page through workflow runs, newest first", returns: OpenApi.of(Views::Page(Views::WorkflowSummary)),
        description: "With eq, range or prefix the runs are searched by search attribute and the answer also carries matched and truncated (Views::WorkflowSearchPage).",
        errors: [422, 429],
        query: {"status" => "running, completed, failed, continued_as_new, ...", "name" => "Exact workflow name (alias: workflow)", "search" => "Part of the id or name",
                "eq" => "Attribute equals: name:value; repeat the parameter for several conditions", "prefix" => "Keyword attribute starts with: name:text; repeat for several",
                "range" => "Attribute between: name:min..max, either end may be empty; repeat for several",
                "build" => "Only runs pinned to this build id or build set (the newest #{SCAN_LIMIT} runs are examined; not with attribute filters)",
                "cursor" => "From the previous page's next_cursor", "limit" => "Page size"}) { |req| Endpoint.serve(Endpoints::Workflows::ListEndpoint.new(self), req) }
      router.post("/workflows", summary: "Start a workflow run (a known id is a no-op)", returns: OpenApi.of(Views::WorkflowSummary), status: 201, errors: [409, 422],
        description: "Answers 200 instead of 201 when the id was already started.",
        body: OpenApi.object({"name" => {type: "string"}, "id" => {type: "string"}, "input" => {description: "Any JSON value"},
                              "search_attributes" => {type: "object", description: "Registered attribute name => value of its type"},
                              "build" => {type: "string", description: "Pin the run to this registered worker build instead of the workflow's default"}}, required: ["name"])) { |req| Endpoint.serve(Endpoints::Workflows::StartEndpoint.new(self), req) }
      router.get("/workflows/:id", summary: "Show one run with its steps", returns: OpenApi.of(Views::WorkflowDetail)) { |req| Endpoint.serve(Endpoints::Workflows::ShowEndpoint.new(self), req) }
      router.get("/workflows/:id/history", summary: "The events of a run", returns: OpenApi.of(Views::Items(HistoryEvent)),
        query: {"after_seq" => "Only events after this sequence number", "limit" => "At most this many events"}) { |req| Endpoint.serve(Endpoints::Workflows::HistoryEndpoint.new(self), req) }
      router.post("/workflows/:id/signal", summary: "Send a signal to a running workflow", status: 204, errors: [409],
        body: OpenApi.object({"name" => {type: "string"}, "payload" => {description: "Any JSON value"}}, required: ["name"])) { |req| Endpoint.serve(Endpoints::Workflows::SignalEndpoint.new(self), req) }
      router.post("/workflows/:id/query", summary: "Ask a run a read-only question", body: OpenApi.object({"name" => {type: "string"}}, required: ["name"]),
        returns: OpenApi.raw({type: "object", required: ["result"], properties: {result: {description: "Any JSON value"}}})) { |req| Endpoint.serve(Endpoints::Workflows::QueryEndpoint.new(self), req) }
      router.post("/workflows/:id/terminate", summary: "Terminate a running workflow at once", status: 204, errors: [409], body: REASON) { |req| Endpoint.serve(Endpoints::Workflows::EndRunEndpoint.new(self, false), req) }
      router.post("/workflows/:id/cancel", summary: "Cancel a running workflow, undoing completed steps that can be undone", status: 204, errors: [409], body: REASON) { |req| Endpoint.serve(Endpoints::Workflows::EndRunEndpoint.new(self, true), req) }
      router.post("/workflows/:id/steps/:step/retry", summary: "Retry a failed activity of a running workflow", status: 204, errors: [409]) { |req| Endpoint.serve(Endpoints::Workflows::RetryStepEndpoint.new(self), req) }
      router.post("/workflows/:id/redrive", summary: "Start a new run from a failed, terminated, cancelled or timed-out one", returns: OpenApi.of(Views::WorkflowSummary), status: 201, errors: [409],
        description: "Answers 200 instead of 201 when the run was already re-driven.") { |req| Endpoint.serve(Endpoints::Workflows::RedriveEndpoint.new(self), req) }
    end

    # One page of runs; by attribute (`eq`, `prefix`, `range`) the page also says how many matched.
    alias Listed = Views::Page(Views::WorkflowSummary) | Views::WorkflowSearchPage

    def list(req : Request) : Listed
      status = req.text("status").try { |s| parse_status(s) }
      offset = Cursor.decode(req.text("cursor"))
      limit = req.int("limit", 50)
      return searched(req, status, offset, limit) if WorkflowSearch.requested?(req)

      filter = Filter.new(req.text("name") || req.text("workflow"), req.text("search"), build_filter(req))

      filter.none? ? indexed(status, offset, limit) : Cursor.page(offset, limit, ->(from : Int32, count : Int32) { scanned(status, filter, from, count) })
    end

    # A build id is 1 to 64 of `A-Za-z0-9_.-` (a set id is a build id too); anything else cannot match a run.
    private def build_filter(req : Request) : String?
      build = req.text("build") || return
      raise Invalid.new("build is not a build id") unless BuildIds.valid?(build)

      build
    end

    # By attribute: the engine's index decides which runs match and says how many it found and whether it stopped looking.
    private def searched(req : Request, status : WorkflowStatus?, offset : Int32, limit : Int32) : Views::WorkflowSearchPage
      raise Invalid.new("search cannot be combined with attribute filters") if req.text("search")
      raise Invalid.new("build cannot be combined with attribute filters") if req.text("build")

      if wait = @searches.attempt(Api.client_network(req.client))
        raise TooManyRequests.new(wait)
      end

      filter = @search.filter(req, status, req.text("name") || req.text("workflow"))
      found = EngineErrors.translate { @client.search(filter, offset, limit) }
      more = offset + limit < found.matched
      Views::WorkflowSearchPage.new(found.states.map { |state| @presenter.summary(state) }, more ? Cursor.encode(offset + limit) : nil,
        found.matched, found.truncated)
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

    # Starts a run from a request body (`name` is checked by the caller); a known id is a no-op, answered `created: false`.
    def start(name : String, body : Hash(String, JSON::Any)) : {Views::WorkflowSummary, Bool}
      id = body["id"]?.try(&.as_s?).presence || UUID.random.to_s
      existing = load(id)
      raise Conflict.new("Run #{id.inspect} is a #{existing.name.inspect} run, not #{name.inspect}") if existing && existing.name != name

      attributes = body["search_attributes"]?
      start_run(name, body["input"]?, id, attributes.try { |value| value.raw.nil? ? nil : value }, WorkflowBuilds.text_of(body, "build"))
      {@presenter.summary(describe(id)), existing.nil?}
    end

    # Starting a known id is a no-op in the engine, so a retried request is safe.
    private def start_run(name : String, input : JSON::Any?, id : String, attributes : JSON::Any? = nil, build : String? = nil) : Nil
      @client.start(name, input, id, search_attributes: attributes, build: build)
    rescue ex : KeyError
      raise NotFound.new("Workflow #{name.inspect} is not registered")
    rescue ex : UnknownBuild
      raise Invalid.new("Build #{Api.clean(build.to_s, 64).inspect} is not registered")
    rescue ex : AttributeError
      raise Invalid.new(EngineErrors.text_of(ex))
    rescue ex : ArgumentError
      raise Invalid.new(ex.message || "Invalid workflow id")
    end

    def detail(id : String) : Views::WorkflowDetail
      @presenter.detail(describe(id))
    end

    def history(id : String, req : Request) : Views::Items(HistoryEvent)
      describe(id) # 404 for unknown runs
      after = req.query["after_seq"]?.try { |text| text.to_i64? || raise Invalid.new("after_seq must be a number") } || 0_i64
      raise Invalid.new("after_seq must be between 0 and #{MAX_SEQ}") unless (0_i64..MAX_SEQ).includes?(after)
      events = @client.history(id, after, req.int("limit", 200))
      # Inputs, outputs and errors travel in the events: they are masked like job payloads.
      shown = events.map { |e| HistoryEvent.new(e.type, JobPayload.redact(e.data), e.step_id, e.attempt, e.ts, e.seq) }
      Views::Items(HistoryEvent).new(shown)
    end

    # Raises NotFound for an unknown run.
    def known!(id : String) : Nil
      describe(id)
    end

    def signal(id : String, name : String, payload : JSON::Any?) : Nil
      raise Conflict.new("Workflow has already finished") unless @client.signal(id, name, payload)
    end

    def query(id : String, name : String) : JSON::Any
      result = begin
        EngineErrors.translate { @client.query(id, name) } # `build` asks Redis who runs the pinned build
      rescue ex : KeyError
        raise NotFound.new(ex.message || "Unknown query")
      end
      JobPayload.redact(JSON.parse(result.to_json))
    end

    def terminate(id : String, reason : String?) : Nil
      ended { @client.terminate(id, reason || "terminated") }
    end

    def cancel(id : String, reason : String?) : Nil
      ended { @client.cancel(id, reason || "cancelled") }
    end

    private def ended(& : -> Bool) : Nil
      raise Conflict.new("Workflow has already finished") unless EngineErrors.translate { yield }
    end

    def retry_step(id : String, step : String) : Nil
      state = describe(id)
      known = @presenter.definition(state).try(&.steps.any? { |s| s.id == step }) || state.steps.has_key?(step)
      raise NotFound.new("Workflow #{id.inspect} has no step #{step.inspect}") unless known

      raise Conflict.new("Only a failed activity of a running workflow can be retried") unless @client.retry_step(id, step)
    end

    # Starts a new run from a closed one; asking again returns the same new run (`created: false`).
    def redrive(id : String) : {Views::WorkflowSummary, Bool}
      original = describe(id)
      unless original.closed? && !original.status.completed? && !original.status.continued_as_new?
        raise Conflict.new("Only a failed, terminated, cancelled or timed-out run can be re-driven")
      end

      # One re-drive per run: asking again (a double click, a second operator) returns the same new run.
      fresh = "#{original.workflow_id}-redrive"
      again = !load(fresh).nil?
      start_run(original.name, original.input, fresh, Workflows.redrive_attributes(original))
      {@presenter.summary(describe(fresh)), !again}
    end

    # The attributes a re-driven run starts with: the run's own, without the ones only the scheduler may set.
    def self.redrive_attributes(original : State) : JSON::Any?
      own = original.search_attributes.reject { |name, _| SearchAttributes::SYSTEM.has_key?(name) }
      own.empty? ? nil : JSON::Any.new(own)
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
    struct Filter
      def initialize(@name : String?, @search : String?, @build : String? = nil)
      end

      def none? : Bool
        @name.nil? && @search.nil? && @build.nil?
      end

      # The build filter takes a build id or the id of its set (a run is pinned to a set and remembers the build that was
      # current then).
      def match?(state : State) : Bool
        return false if @name && state.name != @name
        return false if @build && state.build_id != @build && state.build_set != @build

        @search.nil? || "#{state.workflow_id} #{state.name}".downcase.includes?(@search.not_nil!.downcase)
      end
    end
  end
end
