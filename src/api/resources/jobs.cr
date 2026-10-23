module JoobQUI::Api::Resources
  # Individual jobs: what waits in a queue, is delayed, retrying or processing; lookup by jid; retry and delete,
  # one at a time or in bulk (a bulk call names one place, `state` and for waiting jobs `queue`, and a list of jids).
  class Jobs
    MAX_BULK = 500
    MAX_JID  = 128

    def initialize(@browser : JobBrowser, @catalog : QueueCatalog)
    end

    def routes(router : Router) : Nil
      router.get("/queues/:name/jobs") { |req| list(req, JobState::Waiting, req.params["name"]) }
      router.get("/jobs") { |req| list(req, state(req.text("state")), req.text("queue")) }
      router.get("/jobs/:jid") { |req| show(req.params["jid"]) }
      router.post("/jobs/retry") { |req| Response.ok(bulk(req) { |state, queue, jids| @browser.retry(state, queue, jids) }) }
      router.post("/jobs/delete") { |req| Response.ok(bulk(req) { |state, queue, jids| @browser.delete(state, queue, jids) }) }
      router.post("/jobs/:jid/retry") { |req| one(req.params["jid"]) { |found| @browser.retry(found) } }
      router.delete("/jobs/:jid") { |req| one(req.params["jid"]) { |found| @browser.delete(found) } }
    end

    private def list(req : Request, state : JobState, queue : String?) : Response
      # The delayed set is one set for every queue: it cannot be narrowed without reading all of it.
      raise Error.new(400, "bad_request", "queue does not apply to #{state.wire} jobs") if queue && state.scheduled?
      known!(queue) if queue
      Response.ok(@browser.page(state, queue, Cursor.decode(req.text("cursor")), req.int("limit", 50)))
    end

    private def show(jid : String) : Response
      found = locate(jid)
      Response.ok(@browser.view(found) || raise NotFound.new("Job #{jid} is not readable"))
    end

    # Acts on a job wherever it is found; the state and queue come from where it was.
    private def one(jid : String, & : JobBrowser::Found -> Views::JobOutcome) : Response
      Response.ok(yield locate(jid))
    end

    private def locate(jid : String) : JobBrowser::Found
      jid = jid.strip
      raise Invalid.new("jid must be 1 to #{MAX_JID} characters") if jid.empty? || jid.size > MAX_JID

      found, complete = @browser.find(jid)
      found || raise Error.new(404, "not_found",
        complete ? "No job with jid #{jid}" : "No job with jid #{jid} in the first #{JobBrowser::SEARCH_CAP} entries searched",
        JSON.parse({searched_all: complete, limit: JobBrowser::SEARCH_CAP}.to_json))
    end

    private def bulk(req : Request, & : JobState, String?, Array(String) -> Views::JobOutcome) : Views::JobOutcome
      state = state(req.optional_string("state"))
      queue = req.optional_string("queue")
      known!(queue) if queue
      raise Invalid.new("queue is required for waiting jobs") if state.waiting? && queue.nil?

      yield state, queue, jids(req)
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
