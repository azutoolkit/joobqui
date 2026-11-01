module JoobQUI::Api::Views
  # Why one workflow of a bulk call was not acted on.
  record BulkProblem, id : String, reason : String do
    include JSON::Serializable
  end

  # What a bulk workflow call did. `ids` are the workflows it selected (all of them, also in a dry run); `unattempted`
  # are those it did not get to before the time budget ran out.
  record WorkflowBulkResult, action : String, dry_run : Bool, matched : Int32, truncated : Bool, ids : Array(String),
    succeeded : Int32, missing : Array(String), conflicted : Array(BulkProblem), failed : Array(BulkProblem),
    unattempted : Array(String) do
    include JSON::Serializable
  end
end

module JoobQUI::Api::Resources
  # Terminate, cancel, signal or re-drive many workflows with one call, for operators: name the runs (`ids`, at most
  # 200) or select them with the filters of the list (`all_matching: true` with a `limit` of at most 500 and at least
  # one of `status`, `name`, `search`). `dry_run: true` only says what would be acted on. The runs are acted on one by
  # one by a few fibers, each exactly as the single-workflow endpoints do (a finished run is `conflicted`, an unknown
  # one `missing`), and the call stops starting new ones when its time budget is spent. The whole call is ONE audit event.
  class WorkflowBulk
    include JoobQPro::Workflows

    MAX_IDS      = 200
    MAX_MATCHING = 500
    MAX_ID_CHARS = 256
    MAX_REASON   = 500
    BUDGET       = 20.seconds
    CONCURRENCY  = 4
    ACTIONS      = %w[terminate cancel signal redrive]

    private enum Verdict
      Succeeded
      Missing
      Conflicted
      Failed
    end

    private record Attempt, verdict : Verdict, reason : String? = nil

    # What was chosen: the runs, and whether the list was cut at the limit.
    private record Selection, ids : Array(String), truncated : Bool

    BODY = OpenApi.object({
      "action"       => {type: "string", enum: ACTIONS},
      "ids"          => {type: "array", items: {type: "string"}, minItems: 1, maxItems: MAX_IDS, description: "Name the runs, or use all_matching"},
      "all_matching" => {type: "boolean", description: "Select by filter instead of by id; needs limit and one of status, name, search"},
      "limit"        => {type: "integer", minimum: 1, maximum: MAX_MATCHING, description: "At most this many runs, with all_matching"},
      "status"       => {type: "string", description: "Filter, as in the list"},
      "name"         => {type: "string", description: "Filter: exact workflow name"},
      "search"       => {type: "string", description: "Filter: part of the id or name"},
      "dry_run"      => {type: "boolean", description: "Say what would be acted on and do nothing"},
      "reason"       => {type: "string", description: "For terminate and cancel"},
      "signal"       => {type: "string", description: "The signal's name, for the signal action"},
      "payload"      => {description: "The signal's payload, for the signal action"},
    }, required: ["action"])

    def initialize(@client : Client, @store : Store, @budget : Time::Span = BUDGET, @concurrency : Int32 = CONCURRENCY)
    end

    def routes(router : Router) : Nil
      router.post("/workflows/bulk", summary: "Terminate, cancel, signal or re-drive many workflows at once", body: BODY,
        returns: OpenApi.of(Views::WorkflowBulkResult),
        description: "One call, one audit event. Answers what happened to each workflow: succeeded, missing, conflicted (already finished, or not re-drivable) or failed, with reasons.") do |req|
        Endpoint.serve(Endpoints::WorkflowBulk::RunEndpoint.new(self), req)
      end
    end

    # Acts on the runs the body names or selects; `req` takes the audit event and the caller is told what happened to each run.
    def run(body : Hash(String, JSON::Any), req : Request) : Views::WorkflowBulkResult
      action = body["action"]?.try(&.as_s?) || raise Invalid.new("action must be one of #{ACTIONS.join(", ")}")
      raise Invalid.new("action must be one of #{ACTIONS.join(", ")}") unless ACTIONS.includes?(action)

      dry_run = flag(body, "dry_run")
      matching = flag(body, "all_matching")
      note = req.audit("workflow.bulk_#{action}", Api.clean(target_text(body, matching), 400))
      act = operation(action, body) # a bad request fails before anything is selected, dry run or not
      selection = matching ? matched(body) : named(body)
      ids = selection.ids

      if dry_run
        # Which of the named runs exist; the filter only ever names runs that do.
        found = matching ? ids : ids.select { |id| exists?(id) }
        note.detail = "dry run: #{found.size} matched"
        return Views::WorkflowBulkResult.new(action, true, found.size, selection.truncated, found, 0, ids - found,
          [] of Views::BulkProblem, [] of Views::BulkProblem, [] of String)
      end

      outcome = apply(action, ids, selection.truncated, act)
      note.detail = "#{ids.size} matched: #{outcome.succeeded} succeeded, #{outcome.missing.size} missing, #{outcome.conflicted.size} conflicted, " \
                    "#{outcome.failed.size} failed, #{outcome.unattempted.size} not attempted"
      outcome
    end

    # A boolean field: false when absent or null, a 422 naming the field when it is anything but a boolean.
    private def flag(body : Hash(String, JSON::Any), name : String) : Bool
      value = body[name]?
      return false if value.nil? || value.raw.nil?

      Api.bool_value(value, name)
    end

    # The audit event's target: the filter, or how many runs were named. Never the payload.
    private def target_text(body : Hash(String, JSON::Any), matching : Bool) : String
      return "#{body["ids"]?.try(&.as_a?).try(&.size) || 0} named" unless matching

      parts = %w[status name search].compact_map { |key| body[key]?.try(&.as_s?).presence.try { |value| "#{key}=#{value.inspect}" } }
      "all matching #{parts.join(" ")} limit=#{body["limit"]?.try(&.as_i64?)}"
    end

    # What to do to one run, decided before anything is selected so a bad request fails first.
    private def operation(action : String, body : Hash(String, JSON::Any)) : Proc(String, Attempt)
      reason = body["reason"]?.try(&.as_s?).presence.try { |text| Api.clean(text, MAX_REASON) }
      case action
      when "terminate"
        why = reason || "terminated"
        ->(id : String) { ended(@client.terminate(id, why)) }
      when "cancel"
        why = reason || "cancelled"
        ->(id : String) { ended(@client.cancel(id, why)) }
      when "signal"
        name = body["signal"]?.try(&.as_s?).presence || raise Invalid.new("signal is required for the signal action")
        payload = body["payload"]?
        ->(id : String) { ended(@client.signal(id, name, payload)) }
      else
        ->(id : String) { redrive(id) }
      end
    end

    private def ended(done : Bool) : Attempt
      done ? Attempt.new(Verdict::Succeeded) : Attempt.new(Verdict::Conflicted, "Workflow has already finished")
    end

    # As `Workflows#redrive`, but a run that was re-driven before is not done twice and is said to be conflicted.
    private def redrive(id : String) : Attempt
      original = @client.describe(id)
      unless original.closed? && !original.status.completed? && !original.status.continued_as_new?
        return Attempt.new(Verdict::Conflicted, "Only a failed, terminated, cancelled or timed-out run can be re-driven")
      end

      fresh = "#{original.workflow_id}-redrive"
      return Attempt.new(Verdict::Conflicted, "Already re-driven as #{fresh}") if @store.exists?(fresh)

      @client.start(original.name, original.input, fresh, search_attributes: Workflows.redrive_attributes(original))
      Attempt.new(Verdict::Succeeded)
    end

    private def attempt(id : String, act : Proc(String, Attempt)) : Attempt
      act.call(id)
    rescue WorkflowNotFound
      Attempt.new(Verdict::Missing)
    rescue ConflictError
      Attempt.new(Verdict::Conflicted, "The workflow kept changing; try again")
    rescue ex : ::Redis::Error
      Handler::Log.warn(exception: ex) { "Bulk workflow action failed for #{Api.clean(id, 100)}" }
      Attempt.new(Verdict::Failed, "The data store did not answer")
    rescue ex
      Handler::Log.warn(exception: ex) { "Bulk workflow action failed for #{Api.clean(id, 100)}" }
      Attempt.new(Verdict::Failed, JobPayload.redact_text(Api.clean(ex.message || ex.class.name, 200)) || "Failed")
    end

    # Runs `act` over the ids with `@concurrency` fibers. A fiber takes the next id only while the budget lasts, so a
    # slow store cannot hold the request: what was not started is `unattempted`. Results are kept in the order of the ids.
    private def apply(action : String, ids : Array(String), truncated : Bool, act : Proc(String, Attempt)) : Views::WorkflowBulkResult
      deadline = Time.instant + @budget
      results = Array(Attempt?).new(ids.size, nil)
      queue = ::Channel(Int32).new(ids.size)
      ids.each_index { |index| queue.send(index) }
      queue.close
      finished = ::Channel(Nil).new
      fibers = Math.min(@concurrency, ids.size)
      fibers.times do
        spawn(name: "workflow-bulk") do
          while index = queue.receive?
            break if Time.instant >= deadline

            results[index] = attempt(ids[index], act)
          end
        ensure
          finished.send(nil)
        end
      end
      fibers.times { finished.receive }

      tally(action, ids, results, truncated)
    end

    private def tally(action : String, ids : Array(String), results : Array(Attempt?), truncated : Bool) : Views::WorkflowBulkResult
      succeeded = 0
      missing, unattempted = [] of String, [] of String
      conflicted, failed = [] of Views::BulkProblem, [] of Views::BulkProblem
      ids.each_with_index do |id, index|
        result = results[index]
        next unattempted << id unless result

        case result.verdict
        in .succeeded?  then succeeded += 1
        in .missing?    then missing << id
        in .conflicted? then conflicted << Views::BulkProblem.new(id, result.reason || "")
        in .failed?     then failed << Views::BulkProblem.new(id, result.reason || "")
        end
      end
      Views::WorkflowBulkResult.new(action, false, ids.size, truncated, ids, succeeded, missing, conflicted, failed, unattempted)
    end

    private def named(body : Hash(String, JSON::Any)) : Selection
      raise Invalid.new("Send either ids or all_matching") unless body["ids"]?
      raise Invalid.new("status, name, search and limit go with all_matching") if %w[status name search limit].any? { |key| body[key]? }

      raw = body["ids"].as_a? || raise Invalid.new("ids must be a list")
      raise Invalid.new("ids must not be empty") if raw.empty?
      raise Invalid.new("at most #{MAX_IDS} ids per call") if raw.size > MAX_IDS

      ids = raw.map do |value|
        id = value.as_s? || raise Invalid.new("ids must be strings")
        raise Invalid.new("an id is 1 to #{MAX_ID_CHARS} characters") if id.empty? || id.size > MAX_ID_CHARS
        id
      end
      Selection.new(ids.uniq, false)
    end

    # The same filters as the list. `limit` is required, so selecting by filter is always a decision about how many.
    private def matched(body : Hash(String, JSON::Any)) : Selection
      raise Invalid.new("ids and all_matching cannot be combined") if body["ids"]?

      limit = body["limit"]?.try(&.as_i64?) || raise Invalid.new("limit is required with all_matching (1 to #{MAX_MATCHING})")
      raise Invalid.new("limit must be from 1 to #{MAX_MATCHING}") unless limit.in?(1_i64..MAX_MATCHING.to_i64)

      status = text(body, "status").try { |name| WorkflowStatus.parse?(name) || raise Invalid.new("Unknown status #{name.inspect}") }
      filter = Workflows::Filter.new(text(body, "name"), text(body, "search"))
      raise Invalid.new("all_matching needs at least one of status, name, search") if status.nil? && filter.none?

      want = limit.to_i
      ids = if filter.none?
              @store.ids(status, 0, want + 1)
            else
              @store.ids(status, 0, Workflows::SCAN_LIMIT).compact_map { |id| @store.load(id).try(&.first) }.select { |state| filter.match?(state) }.map(&.workflow_id).first(want + 1)
            end
      Selection.new(ids.first(want), ids.size > want)
    end

    private def text(body : Hash(String, JSON::Any), key : String) : String?
      value = body[key]?
      return if value.nil? || value.raw.nil?

      value.as_s?.presence || raise Invalid.new("#{key} must be a non-empty string")
    end

    private def exists?(id : String) : Bool
      @store.exists?(id)
    rescue ArgumentError
      false
    end
  end
end
