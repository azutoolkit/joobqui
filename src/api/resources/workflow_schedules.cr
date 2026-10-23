module JoobQUI::Api::Resources
  # Workflow schedules: recurring starts of a workflow, kept by the joobq-pro engine. They are NOT the JoobQ cron and
  # interval jobs of `Schedules` (`/schedules`); these routes are `/workflow-schedules`.
  #
  # Creating, changing and deleting a schedule is admin: it keeps starting runs with nobody present. Pausing, resuming,
  # triggering and backfilling are operator, like starting a workflow. A schedule fires only in a process that runs the
  # engine's scheduler (a joobq-pro `Worker`, or this server with `JOOBQUI_WORKFLOW_SCHEDULER=true`); `GET
  # /workflow-scheduler` says whether any is alive. The schedule's input travels in Redis and in answers like any
  # workflow input: masked by key. Audit rows hold the id, the workflow and the names of changed fields, never the input.
  class WorkflowSchedules
    alias Engine = JoobQPro::Workflows

    MAX_BACKFILL_SPAN = 366.days
    UPCOMING          = 5
    FIELDS            = %w[workflow cron interval_ms timezone input overlap catchup_window_ms jitter_ms max_runs start_at end_at paused search_attributes note]
    MAX_NOTE          = 500

    SCHEDULE_BODY = OpenApi.object({
      "id"                => {type: "string", description: "Letters, digits, _ and -, at most 64 (create only)"},
      "workflow"          => {type: "string"},
      "cron"              => {type: "string", description: "Five fields, evaluated in timezone; give cron or interval_ms"},
      "interval_ms"       => {type: "integer", minimum: 1000},
      "timezone"          => {type: "string", description: "IANA name, default UTC"},
      "input"             => {description: "Any JSON value"},
      "overlap"           => {type: "string", enum: Engine::OverlapPolicy.values.map(&.to_s.underscore)},
      "catchup_window_ms" => {type: "integer"},
      "jitter_ms"         => {type: "integer"},
      "max_runs"          => {type: "integer"},
      "start_at"          => {description: "Epoch ms or RFC 3339"},
      "end_at"            => {description: "Epoch ms or RFC 3339"},
      "paused"            => {type: "boolean"},
      "search_attributes" => {type: "object"},
      "note"              => {type: "string"},
    })

    # `retention_days` is JOOBQUI_WORKFLOW_RETENTION_DAYS when set: finished runs older than that are deleted, so a backfill
    # may not reach further back (it would start the deleted runs again).
    def initialize(@schedules : Engine::Schedules, @store : Engine::Store, @presenter : WorkflowPresenter, @in_process : Bool = false,
                   @retention_days : Int32? = nil)
    end

    def routes(router : Router) : Nil
      router.get("/workflow-schedules", summary: "List the workflow schedules", returns: OpenApi.of(Views::Page(Views::WorkflowSchedule)),
        query: {"cursor" => "From the previous page's next_cursor", "limit" => "Page size"}) { |req| list(req) }
      router.get("/workflow-schedules/:id", summary: "Show one workflow schedule with its next runs", returns: OpenApi.of(Views::WorkflowSchedule), errors: [404]) { |req| Response.ok(one(req.params["id"])) }
      router.post("/workflow-schedules", role: Role::Admin, summary: "Create a workflow schedule", returns: OpenApi.of(Views::WorkflowSchedule), status: 201, errors: [409, 422],
        body: SCHEDULE_BODY) { |req| create(req) }
      router.put("/workflow-schedules/:id", role: Role::Admin, summary: "Change a workflow schedule (fields left out keep their value)", returns: OpenApi.of(Views::WorkflowSchedule), errors: [404, 422],
        body: SCHEDULE_BODY) { |req| update(req) }
      router.delete("/workflow-schedules/:id", role: Role::Admin, summary: "Delete a workflow schedule (runs it started are left alone)", status: 204, errors: [404]) { |req| delete(req) }
      router.post("/workflow-schedules/:id/pause", summary: "Pause a workflow schedule", returns: OpenApi.of(Views::WorkflowSchedule), errors: [404]) { |req| pause(req, true) }
      router.post("/workflow-schedules/:id/resume", summary: "Resume a paused workflow schedule from now", returns: OpenApi.of(Views::WorkflowSchedule), errors: [404]) { |req| pause(req, false) }
      router.post("/workflow-schedules/:id/trigger", summary: "Start a run of the schedule now", returns: OpenApi.of(Views::ScheduleTriggered), status: 201, errors: [404, 422],
        description: "Obeys the overlap policy; answers 200 instead of 201 when no run was started. The next fire time does not move.",
        body: OpenApi.object({"overlap" => {type: "string", enum: Engine::OverlapPolicy.values.map(&.to_s.underscore)}})) { |req| trigger(req) }
      router.post("/workflow-schedules/:id/backfill", summary: "Start the runs of the fire times in a past range", returns: OpenApi.of(Views::ScheduleBackfilled), errors: [404, 422],
        description: "At most 366 days and 1000 fire times; runs that exist are not started again.",
        body: OpenApi.object({"from" => {description: "Epoch ms or RFC 3339"}, "to" => {description: "Epoch ms or RFC 3339, not in the future"},
                              "overlap" => {type: "string", enum: Engine::OverlapPolicy.values.map(&.to_s.underscore)}}, required: ["from", "to"])) { |req| backfill(req) }
      router.get("/workflow-scheduler", summary: "Whether anything is firing workflow schedules", returns: OpenApi.of(Views::SchedulerStatus)) { |_| Response.ok(status) }
    end

    # ---- reading --------------------------------------------------------------------------

    private def list(req : Request) : Response
      offset = Cursor.decode(req.text("cursor"))
      limit = req.int("limit", 50)
      # The ids decide whether there is more, as in the workflow list: a schedule deleted while the page is read must not
      # end the list early.
      ids = EngineErrors.translate { @store.redis.zrange(@schedules.all_key, offset, offset + limit) }.map(&.to_s)
      rows = ids.first(limit).compact_map { |id| EngineErrors.translate { @schedules.describe(id, UPCOMING) } }.map { |info| view(info) }
      Response.ok(Views::Page(Views::WorkflowSchedule).new(rows, ids.size > limit ? Cursor.encode(offset + limit) : nil))
    end

    private def one(id : String) : Views::WorkflowSchedule
      info = EngineErrors.translate { @schedules.describe(id, UPCOMING) } || raise NotFound.new("Workflow schedule #{Api.clean(id, 100).inspect} does not exist")
      view(info)
    end

    private def view(info : Engine::ScheduleInfo) : Views::WorkflowSchedule
      s = info.schedule
      state = info.completed ? "completed" : (s.paused ? "paused" : "active")
      Views::WorkflowSchedule.new(s.id, s.workflow, state, s.cron, s.interval_ms, s.timezone, s.overlap.to_s.underscore, s.catchup_window_ms,
        s.jitter_ms, s.max_runs, s.start_at, s.end_at, s.paused, JobPayload.redact(s.input), @presenter.attributes(s.search_attributes),
        s.note.try { |text| JobPayload.redact_text(text) }, s.created_at, s.updated_at, state == "active" ? info.next_run : nil, info.upcoming, info.last_run,
        info.last_started_at, info.last_workflow_id, info.last_outcome, info.running_workflow_id, info.runs, info.skipped, info.missed,
        info.buffered, info.completed)
    end

    # The scheduler's lease is held by the process that fires schedules, whichever it is.
    private def status : Views::SchedulerStatus
      redis = @store.redis
      key = @store.key("sched", "leader")
      alive = !redis.get(key).nil?
      left = alive ? redis.pttl(key) : nil
      Views::SchedulerStatus.new(@in_process, alive, left && left > 0 ? left : nil)
    end

    # ---- changing ---------------------------------------------------------------------------

    private def create(req : Request) : Response
      body = req.object
      id = req.string("id")
      raise Conflict.new("Workflow schedule #{Api.clean(id, 100).inspect} already exists") if EngineErrors.translate { @schedules.get(id) }
      unknown = body.keys - FIELDS - ["id"]
      raise Invalid.new("Unknown field #{Api.clean(unknown.first, 60).inspect}") unless unknown.empty?

      workflow = req.string("workflow")
      note = req.audit("workflow_schedule.create", Api.clean(id, 100), "workflow #{Api.clean(workflow, 100)}")
      schedule = Engine::Schedule.new(id, workflow)
      EngineErrors.translate do
        apply(schedule, body)
        note.detail = timing(schedule)
        ensure_registered(schedule)
        @schedules.create(schedule)
      end
      Response.created(one(id))
    end

    private def update(req : Request) : Response
      id = req.params["id"]
      body = req.object
      unknown = body.keys - FIELDS
      raise Invalid.new("Unknown field #{Api.clean(unknown.first, 60).inspect}") unless unknown.empty?
      raise Invalid.new("Send the fields to change") if body.empty?

      note = req.audit("workflow_schedule.update", Api.clean(id, 100), "fields #{body.keys.join(", ")}")
      EngineErrors.translate do
        schedule = @schedules.get(id) || raise Engine::ScheduleNotFound.new(id)
        before = schedule.workflow
        apply(schedule, body)
        ensure_registered(schedule) if schedule.workflow != before
        @schedules.update(schedule)
      end
      Response.ok(one(id))
    end

    private def delete(req : Request) : Response
      id = req.params["id"]
      req.audit("workflow_schedule.delete", Api.clean(id, 100))
      EngineErrors.translate { @schedules.delete(id) } ? Response.no_content : raise NotFound.new("Workflow schedule #{Api.clean(id, 100).inspect} does not exist")
    end

    private def pause(req : Request, paused : Bool) : Response
      id = req.params["id"]
      req.audit(paused ? "workflow_schedule.pause" : "workflow_schedule.resume", Api.clean(id, 100))
      EngineErrors.translate { paused ? @schedules.pause(id) : @schedules.resume(id) }
      Response.ok(one(id))
    end

    private def trigger(req : Request) : Response
      id = req.params["id"]
      overlap = overlap_of(req.object["overlap"]?)
      ensure_active(id)
      note = req.audit("workflow_schedule.trigger", Api.clean(id, 100))
      launched = EngineErrors.translate { @schedules.trigger(id, overlap) }
      note.detail = launched.outcome.to_s.underscore
      answer = Views::ScheduleTriggered.new(launched.outcome.to_s.underscore, launched.workflow_id)
      launched.outcome.started? ? Response.created(answer) : Response.ok(answer)
    end

    private def backfill(req : Request) : Response
      id = req.params["id"]
      body = req.object
      from = instant(body["from"]?, "from") || raise Invalid.new("from is required")
      to = instant(body["to"]?, "to") || raise Invalid.new("to is required")
      raise Invalid.new("from must not be after to") if from > to
      raise Invalid.new("to must not be in the future") if to > Time.utc + 5.seconds
      raise Invalid.new("A backfill covers at most #{MAX_BACKFILL_SPAN.total_days.to_i} days") if to - from > MAX_BACKFILL_SPAN

      @retention_days.try do |days|
        oldest = Time.utc - days.days
        raise Invalid.new("Finished workflows are deleted after #{days} days, so a backfill cannot start before #{oldest.to_rfc3339}: a run deleted since would be started again") if from < oldest
      end
      schedule = EngineErrors.translate { @schedules.get(id) } || raise NotFound.new("Workflow schedule #{Api.clean(id, 100).inspect} does not exist")
      ensure_active(id)
      overlap = overlap_of(body["overlap"]?) || schedule.overlap
      note = req.audit("workflow_schedule.backfill", Api.clean(id, 100), "#{from.to_rfc3339} to #{to.to_rfc3339}")
      wanted = fire_runs(schedule, from, to)
      existing = wanted.select { |run| @store.exists?(run) }
      returned = EngineErrors.translate { @schedules.backfill(id, from, to, overlap) }
      started = returned - existing
      note.detail = "#{from.to_rfc3339} to #{to.to_rfc3339}: #{started.size} started, #{existing.size} existed, #{wanted.size - returned.size} skipped"
      Response.ok(Views::ScheduleBackfilled.new(from.to_unix_ms, to.to_unix_ms, started.size, started, existing.size, wanted.size - returned.size))
    end

    # The run ids of the fire times in the range (what the engine's backfill goes through), at most the engine's cap.
    private def fire_runs(schedule : Engine::Schedule, from : Time, to : Time) : Array(String)
      runs = [] of String
      cursor = from.to_unix_ms - 1
      while (fire = schedule.next_fire(cursor)) && fire <= to.to_unix_ms && runs.size <= Engine::Schedules::MAX_BACKFILL
        runs << schedule.run_id(fire)
        cursor = fire
      end
      runs
    end

    # A paused or finished schedule starts nothing by hand either: resume it first, so what it does is what it says.
    private def ensure_active(id : String) : Nil
      info = EngineErrors.translate { @schedules.describe(id, 0) } || raise NotFound.new("Workflow schedule #{Api.clean(id, 100).inspect} does not exist")
      raise Conflict.new("Workflow schedule #{Api.clean(id, 100).inspect} is paused; resume it first") if info.schedule.paused
      raise Conflict.new("Workflow schedule #{Api.clean(id, 100).inspect} has completed (its runs or end time are used up)") if info.completed
    end

    # ---- reading a body ---------------------------------------------------------------------

    # Sets the fields the body names on the schedule. Absent fields keep their value; `null` clears an optional one.
    private def apply(schedule : Engine::Schedule, body : Hash(String, JSON::Any)) : Nil
      body.each do |key, value|
        case key
        when "workflow"          then schedule.workflow = value.as_s?.presence || raise Invalid.new("workflow must be a name")
        when "cron"              then schedule.cron = optional_string(value, key)
        when "interval_ms"       then schedule.interval_ms = optional_int(value, key)
        when "timezone"          then schedule.timezone = value.as_s?.presence || raise Invalid.new("timezone must be an IANA name")
        when "input"             then schedule.input = value
        when "overlap"           then schedule.overlap = overlap_of(value) || raise Invalid.new("overlap must be one of #{overlaps}")
        when "catchup_window_ms" then schedule.catchup_window_ms = optional_int(value, key) || raise Invalid.new("#{key} must be a whole number")
        when "jitter_ms"         then schedule.jitter_ms = optional_int(value, key) || raise Invalid.new("#{key} must be a whole number")
        when "max_runs"          then schedule.max_runs = optional_int(value, key)
        when "start_at"          then schedule.start_at = instant(value, key).try(&.to_unix_ms)
        when "end_at"            then schedule.end_at = instant(value, key).try(&.to_unix_ms)
        when "paused"            then schedule.paused = value.as_bool? || raise Invalid.new("paused must be true or false")
        when "search_attributes" then schedule.search_attributes = attributes(value)
        when "note"              then schedule.note = optional_string(value, key).try { |text| Api.clean(text, MAX_NOTE) }
        end
      end
    end

    private def attributes(value : JSON::Any) : Hash(String, JSON::Any)
      return {} of String => JSON::Any if value.raw.nil?

      value.as_h? || raise Invalid.new("search_attributes must be an object of name => value")
    end

    private def optional_string(value : JSON::Any, key : String) : String?
      return if value.raw.nil?

      value.as_s? || raise Invalid.new("#{key} must be text or null")
    end

    private def optional_int(value : JSON::Any, key : String) : Int64?
      return if value.raw.nil?

      value.as_i64? || raise Invalid.new("#{key} must be a whole number or null")
    end

    # Epoch milliseconds or an RFC 3339 timestamp; nil for null or absent.
    private def instant(value : JSON::Any?, key : String) : Time?
      return if value.nil? || value.raw.nil?

      if (ms = value.as_i64?)
        Time.unix_ms(ms)
      elsif (text = value.as_s?)
        Time.parse_rfc3339(text)
      else
        raise Invalid.new("#{key} must be epoch milliseconds or an RFC 3339 time")
      end
    rescue Time::Format::Error | ArgumentError
      raise Invalid.new("#{key} must be epoch milliseconds or an RFC 3339 time")
    end

    private def overlaps : String
      Engine::OverlapPolicy.values.map(&.to_s.underscore).join(", ")
    end

    private def overlap_of(value : JSON::Any?) : Engine::OverlapPolicy?
      return if value.nil? || value.raw.nil?

      Engine::OverlapPolicy.parse?(value.as_s? || "") || raise Invalid.new("overlap must be one of #{overlaps}")
    end

    # A schedule for a workflow nobody has registered would only fail at every fire time.
    private def ensure_registered(schedule : Engine::Schedule) : Nil
      return if @store.latest_definition(schedule.workflow)

      raise Invalid.new("Workflow #{Api.clean(schedule.workflow, 100).inspect} is not registered")
    end

    private def timing(schedule : Engine::Schedule) : String
      Api.clean("#{schedule.workflow} #{schedule.cron ? "cron #{schedule.cron} #{schedule.timezone}" : "every #{schedule.interval_ms} ms"}#{schedule.paused ? " (paused)" : ""}", 255)
    end
  end
end
