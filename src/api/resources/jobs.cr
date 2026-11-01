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
      router.get("/queues/:name/jobs", summary: "Page through a queue's waiting jobs", returns: OpenApi.of(Views::JobPage), query: PAGING) { |req| Endpoint.serve(Endpoints::Jobs::QueueJobsEndpoint.new(self), req) }
      router.get("/jobs", summary: "Page through jobs in one state, optionally of one queue", returns: OpenApi.of(Views::JobPage),
        query: PAGING.merge({"state" => "waiting, processing, delayed, retrying or dead", "queue" => "Only this queue"})) { |req| Endpoint.serve(Endpoints::Jobs::ListEndpoint.new(self), req) }
      router.get("/jobs/:jid", summary: "Find a job by its jid", returns: OpenApi.of(Views::Job), errors: [429]) { |req| Endpoint.serve(Endpoints::Jobs::ShowEndpoint.new(self), req) }
      router.post("/jobs/retry", summary: "Retry jobs in bulk (a dead job is re-driven, a delayed one runs now)", returns: OpenApi.of(Views::JobOutcome), body: BULK) { |req| Endpoint.serve(Endpoints::Jobs::BulkEndpoint.new(self, true), req) }
      router.post("/jobs/delete", summary: "Delete jobs in bulk", returns: OpenApi.of(Views::JobOutcome), body: BULK) { |req| Endpoint.serve(Endpoints::Jobs::BulkEndpoint.new(self, false), req) }
      router.post("/jobs/:jid/retry", summary: "Retry one job", returns: OpenApi.of(Views::JobOutcome), errors: [409]) { |req| Endpoint.serve(Endpoints::Jobs::OneEndpoint.new(self, true), req) }
      router.delete("/jobs/:jid", summary: "Delete one job", returns: OpenApi.of(Views::JobOutcome), errors: [409]) { |req| Endpoint.serve(Endpoints::Jobs::OneEndpoint.new(self, false), req) }
    end

    # What a listing may ask for: the delayed set is one set for every queue, so it cannot be narrowed without reading all of it.
    def scope!(state : JobState, queue : String?) : Nil
      raise Error.new(400, "bad_request", "queue does not apply to #{state.wire} jobs") if queue && state.scheduled?
      known!(queue) if queue
    end

    def page(state : JobState, queue : String?, offset : Int32, limit : Int32) : Views::JobPage
      @browser.page(state, queue, offset, limit)
    end

    def show(jid : String, client : String) : Views::Job
      if wait = @lookups.attempt(Api.client_network(client))
        raise TooManyRequests.new(wait)
      end
      found = locate(jid)
      @browser.view(found) || raise NotFound.new("Job #{jid} is not readable")
    end

    def retry(jid : String, req : Request) : Views::JobOutcome
      one(jid, req, "jobs.retry") { |found| @browser.retry(found) }
    end

    def delete(jid : String, req : Request) : Views::JobOutcome
      one(jid, req, "jobs.delete") { |found| @browser.delete(found) }
    end

    def retry_bulk(state : JSON::Any?, queue : JSON::Any?, jids : JSON::Any?, req : Request) : Views::JobOutcome
      bulk(state, queue, jids, req, "jobs.retry") { |s, q, list| @browser.retry(s, q, list) }
    end

    def delete_bulk(state : JSON::Any?, queue : JSON::Any?, jids : JSON::Any?, req : Request) : Views::JobOutcome
      bulk(state, queue, jids, req, "jobs.delete") { |s, q, list| @browser.delete(s, q, list) }
    end

    # Acts on a job wherever it is found; the state and queue come from where it was.
    private def one(jid : String, req : Request, action : String, & : JobBrowser::Found -> Views::JobOutcome) : Views::JobOutcome
      note = req.audit(action, "job #{Api.clean(jid, MAX_JID)}")
      found = locate(jid)
      outcome = yield found
      note.detail = "#{found.state.wire}#{found.queue.try { |q| " in #{Api.clean(q, 80)}" }}, #{outcome.succeeded} done"
      outcome
    end

    private def locate(jid : String) : JobBrowser::Found
      jid = jid.strip
      raise Invalid.new("jid must be 1 to #{MAX_JID} characters") if jid.empty? || jid.size > MAX_JID

      found, complete = @browser.find(jid)
      found || raise Error.new(404, "not_found",
        complete ? "No job with jid #{jid}" : "No job with jid #{jid} in the first #{JobBrowser::SEARCH_CAP} entries searched",
        JSON.parse({searched_all: complete, limit: JobBrowser::SEARCH_CAP}.to_json))
    end

    private def bulk(state_raw : JSON::Any?, queue_raw : JSON::Any?, jids_raw : JSON::Any?, req : Request, action : String, & : JobState, String?, Array(String) -> Views::JobOutcome) : Views::JobOutcome
      state = state(state_raw.try(&.as_s?).presence)
      queue = queue_raw.try(&.as_s?).presence
      known!(queue) if queue
      raise Invalid.new("queue is required for waiting jobs") if state.waiting? && queue.nil?

      list = jids(jids_raw)
      scope = "#{state.wire}#{queue.try { |q| "/#{Api.clean(q, 80)}" }}"
      note = req.audit(action, scope, "#{list.size} jid#{"s" unless list.size == 1}")
      outcome = yield state, queue, list
      note.detail = "#{list.size} jid#{"s" unless list.size == 1}, #{outcome.succeeded} done"
      outcome
    end

    def state(text : String?) : JobState
      JobState.from_wire?(text) || raise Invalid.new("state must be one of #{JobState.values.map(&.wire).join(", ")}")
    end

    private def known!(queue : String) : Nil
      raise NotFound.new("Queue #{queue.inspect} does not exist") unless @catalog.includes?(queue)
    end

    private def jids(raw : JSON::Any?) : Array(String)
      list = raw.try(&.as_a?) || raise Invalid.new("jids must be a list")
      raise Invalid.new("jids must not be empty") if list.empty?
      raise Invalid.new("at most #{MAX_BULK} jids per call") if list.size > MAX_BULK

      list.map do |j|
        jid = j.as_s? || raise Invalid.new("jids must be strings")
        raise Invalid.new("a jid is 1 to #{MAX_JID} characters") if jid.empty? || jid.size > MAX_JID
        jid
      end
    end
  end
end
