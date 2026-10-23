module JoobQUI::Api::Resources
  # Individual jobs: what waits in a queue, is delayed, retrying or processing; lookup by jid; retry and delete,
  # one at a time or in bulk (a bulk call names one place, `state` and for waiting jobs `queue`, and a list of jids).
  class Jobs
    MAX_BULK = 500
    MAX_JID  = 128

    PAGING = {"cursor" => "From the previous page's next_cursor", "limit" => "Page size"}
    BULK   = OpenApi.object({"state" => {type: "string", enum: %w[waiting processing delayed retrying dead]}, "queue" => {type: "string", description: "Required for waiting jobs"},
                             "jids" => {type: "array", items: {type: "string"}, minItems: 1, maxItems: MAX_BULK}}, required: ["state", "jids"])

    # Looking up a jid reads up to `JobBrowser::SEARCH_CAP` entries when it is not found, and is open to viewers: a client
    # may do it this often.
    LOOKUPS = 60

    def initialize(@browser : JobBrowser, @catalog : QueueCatalog, @lookups : LoginThrottle = LoginThrottle.shared("job-lookup", LOOKUPS, 1.minute))
    end

    def routes(router : Router) : Nil
      router.get("/queues/:name/jobs", summary: "Page through a queue's waiting jobs", returns: OpenApi.of(Views::JobPage), query: PAGING) { |req| list(req, JobState::Waiting, req.params["name"]) }
      router.get("/jobs", summary: "Page through jobs in one state, optionally of one queue", returns: OpenApi.of(Views::JobPage),
        query: PAGING.merge({"state" => "waiting, processing, delayed, retrying or dead", "queue" => "Only this queue"})) { |req| list(req, state(req.text("state")), req.text("queue")) }
      router.get("/jobs/:jid", summary: "Find a job by its jid", returns: OpenApi.of(Views::Job), errors: [429]) { |req| show(req) }
      router.post("/jobs/retry", summary: "Retry jobs in bulk (a dead job is re-driven, a delayed one runs now)", returns: OpenApi.of(Views::JobOutcome), body: BULK) { |req| Response.ok(bulk(req, "jobs.retry") { |state, queue, jids| @browser.retry(state, queue, jids) }) }
      router.post("/jobs/delete", summary: "Delete jobs in bulk", returns: OpenApi.of(Views::JobOutcome), body: BULK) { |req| Response.ok(bulk(req, "jobs.delete") { |state, queue, jids| @browser.delete(state, queue, jids) }) }
      router.post("/jobs/:jid/retry", summary: "Retry one job", returns: OpenApi.of(Views::JobOutcome), errors: [409]) { |req| one(req, "jobs.retry") { |found| @browser.retry(found) } }
      router.delete("/jobs/:jid", summary: "Delete one job", returns: OpenApi.of(Views::JobOutcome), errors: [409]) { |req| one(req, "jobs.delete") { |found| @browser.delete(found) } }
    end

    private def list(req : Request, state : JobState, queue : String?) : Response
      # The delayed set is one set for every queue: it cannot be narrowed without reading all of it.
      raise Error.new(400, "bad_request", "queue does not apply to #{state.wire} jobs") if queue && state.scheduled?
      known!(queue) if queue
      Response.ok(@browser.page(state, queue, Cursor.decode(req.text("cursor")), req.int("limit", 50)))
    end

    private def show(req : Request) : Response
      if wait = @lookups.attempt(Api.client_network(req.client))
        raise TooManyRequests.new(wait)
      end
      found = locate(req.params["jid"])
      Response.ok(@browser.view(found) || raise NotFound.new("Job #{req.params["jid"]} is not readable"))
    end

    # Acts on a job wherever it is found; the state and queue come from where it was.
    private def one(req : Request, action : String, & : JobBrowser::Found -> Views::JobOutcome) : Response
      jid = req.params["jid"]
      note = req.audit(action, "job #{Api.clean(jid, MAX_JID)}")
      found = locate(jid)
      outcome = yield found
      note.detail = "#{found.state.wire}#{found.queue.try { |q| " in #{Api.clean(q, 80)}" }}, #{outcome.succeeded} done"
      Response.ok(outcome)
    end

    private def locate(jid : String) : JobBrowser::Found
      jid = jid.strip
      raise Invalid.new("jid must be 1 to #{MAX_JID} characters") if jid.empty? || jid.size > MAX_JID

      found, complete = @browser.find(jid)
      found || raise Error.new(404, "not_found",
        complete ? "No job with jid #{jid}" : "No job with jid #{jid} in the first #{JobBrowser::SEARCH_CAP} entries searched",
        JSON.parse({searched_all: complete, limit: JobBrowser::SEARCH_CAP}.to_json))
    end

    private def bulk(req : Request, action : String, & : JobState, String?, Array(String) -> Views::JobOutcome) : Views::JobOutcome
      state = state(req.optional_string("state"))
      queue = req.optional_string("queue")
      known!(queue) if queue
      raise Invalid.new("queue is required for waiting jobs") if state.waiting? && queue.nil?

      list = jids(req)
      scope = "#{state.wire}#{queue.try { |q| "/#{Api.clean(q, 80)}" }}"
      note = req.audit(action, scope, "#{list.size} jid#{"s" unless list.size == 1}")
      outcome = yield state, queue, list
      note.detail = "#{list.size} jid#{"s" unless list.size == 1}, #{outcome.succeeded} done"
      outcome
    end

    private def state(text : String?) : JobState
      JobState.from_wire?(text) || raise Invalid.new("state must be one of #{JobState.values.map(&.wire).join(", ")}")
    end

    private def known!(queue : String) : Nil
      raise NotFound.new("Queue #{queue.inspect} does not exist") unless @catalog.includes?(queue)
    end

    private def jids(req : Request) : Array(String)
      raw = req.object["jids"]?.try(&.as_a?) || raise Invalid.new("jids must be a list")
      raise Invalid.new("jids must not be empty") if raw.empty?
      raise Invalid.new("at most #{MAX_BULK} jids per call") if raw.size > MAX_BULK

      raw.map do |j|
        jid = j.as_s? || raise Invalid.new("jids must be strings")
        raise Invalid.new("a jid is 1 to #{MAX_JID} characters") if jid.empty? || jid.size > MAX_JID
        jid
      end
    end
  end
end
