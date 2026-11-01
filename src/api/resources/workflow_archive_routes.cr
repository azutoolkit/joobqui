module JoobQUI::Api::Resources
  # The archive of finished workflows (see `Api::WorkflowArchive`): list the archived runs, read one (its final state and a page
  # of its events) and replay it against the code deployed now. Without an archive every route answers 404.
  #
  # Reading is for viewers, with every payload masked once more on the way out whatever the archive was told to do (a
  # file written with `JOOBQUI_WORKFLOW_ARCHIVE_REDACT=false` holds plain payloads), and the final state shown without payloads
  # (they are in the events). Replay is an operator's, like replaying a live run, and changes nothing; a redacted copy cannot be
  # replayed.
  #
  # Reading a copy decompresses the whole file (at most the archive's `max_bytes`), so at most `MAX_HEAVY` reads, listings and
  # replays run at once (429 beyond that), each client may read `LOOKUPS` times a minute, and a page of events is cut at
  # `MAX_PAGE_BYTES`.
  class WorkflowArchiveRoutes
    include JoobQPro::Workflows
    include ReplayPresentation

    MAX_HEAVY       =              2
    LOOKUPS         =             60
    MAX_EVENTS      =            500
    MAX_PAGE_BYTES  =      2_000_000
    MAX_EVENT_BYTES =        131_072 # one event's data above this is announced by its size, as the live stream does
    MAX_SEQ         = 10_000_000_i64 # the engine caps histories far below this

    def initialize(@archive : Archive?, @store : Store, @presenter : WorkflowPresenter, @max_events : Int32 = WorkflowLifecycle::MAX_REPLAY_EVENTS,
                   @max_bytes : Int64 = WorkflowLifecycle::MAX_REPLAY_BYTES.to_i64, @heavy : Gate = Gate.new(MAX_HEAVY),
                   @lookups : LoginThrottle = LoginThrottle.shared("workflow-archive", LOOKUPS, 1.minute))
    end

    def routes(router : Router) : Nil
      router.get("/workflow-archive", summary: "Runs exported to the archive before retention deleted them, newest first", returns: OpenApi.of(Views::Page(Views::ArchiveItem)),
        errors: [404, 422, 429, 503],
        description: "Paged by position in the directory listing: a run archived meanwhile can shift later pages by one. An entry with unreadable: true has a damaged header and cannot be opened.", query: {"cursor" => "From the previous page's next_cursor", "limit" => "Page size"}) { |req| Endpoint.serve(Endpoints::WorkflowArchive::ListEndpoint.new(self), req) }
      router.get("/workflow-archive/:id", summary: "An archived run: its final state and a page of its events", returns: OpenApi.of(Views::ArchivedRun), errors: [404, 422, 429, 503],
        description: "Payloads are masked. A redacted archive keeps no payloads at all. Events are read after_seq, at most limit and about 2 MB at a time; next_after_seq continues.",
        query: {"after_seq" => "Only events after this sequence number", "limit" => "At most this many events (1 to #{MAX_EVENTS})"}) { |req| Endpoint.serve(Endpoints::WorkflowArchive::ShowEndpoint.new(self), req) }
      router.post("/workflow-archive/:id/replay", summary: "Replay an archived run's history against the definition registered now", returns: OpenApi.of(Views::ReplayView),
        errors: [404, 409, 422, 429, 503], description: "Changes nothing. A divergence is an answer (ok: false). 409 archive_redacted for a redacted copy, which cannot be replayed.") { |req| Endpoint.serve(Endpoints::WorkflowArchive::ReplayEndpoint.new(self), req) }
    end

    def list(req : Request) : Views::Page(Views::ArchiveItem)
      archive = configured
      throttle(req)
      offset = Cursor.decode(req.text("cursor"))
      limit = req.int("limit", 50)
      entries = @heavy.hold(2) { EngineErrors.translate { archive.list(offset, limit + 1) } }
      items = entries.first(limit).map { |entry| Views::ArchiveItem.new(entry.run_id, entry.archived_at, entry.bytes, entry.run_id.starts_with?('?')) }
      Views::Page(Views::ArchiveItem).new(items, entries.size > limit ? Cursor.encode(offset + limit) : nil)
    end

    def show(req : Request) : Views::ArchivedRun
      archive = configured
      throttle(req)
      id = req.params["id"]
      after = req.query["after_seq"]?.try { |text| text.to_i64? || raise Invalid.new("after_seq must be a number") } || 0_i64
      raise Invalid.new("after_seq must be between 0 and #{MAX_SEQ}") unless (0_i64..MAX_SEQ).includes?(after)

      limit = req.int("limit", 200, MAX_EVENTS)
      # The gate covers everything that holds the whole run in memory: the read, the state copy and the page.
      @heavy.hold(2) do
        run = read(archive, id)
        page, next_after = events_page(run.events, after, limit)
        Views::ArchivedRun.new(run.run_id, run.archived_at, run.redacted, summary(run.summary), run.final_state.try { |state| @presenter.detail(cleared(run, state), live: false) },
          page, run.events.size, next_after)
      end
    end

    def replay(req : Request) : Views::ReplayView
      archive = configured
      id = req.params["id"]
      req.audit("workflow_archive.replay", Api.clean(id, 200))
      @heavy.hold(2) do
        run = read(archive, id)
        raise Error.new(409, "archive_redacted", "The archived history was redacted, so it cannot be replayed") if run.redacted

        check_size(run.events)
        definition = @store.latest_definition(run.summary.name) || raise NotFound.new("Workflow #{Api.clean(run.summary.name, 100).inspect} is not registered")
        replay_view(JoobQPro::Workflows.replay(run.events, definition))
      end
    end

    private def configured : Archive
      @archive || raise NotFound.new("The workflow archive is not configured")
    end

    private def read(archive : Archive, id : String) : ArchivedRun
      found = begin
        EngineErrors.translate { archive.read(id) }
      rescue Unavailable
        raise Unavailable.new("This archived run cannot be read")
      end
      found || raise NotFound.new("Workflow #{Api.clean(id, 200).inspect} is not in the archive")
    end

    # The same limits as the replay of a live run, applied to what the archive returned.
    private def check_size(events : Array(HistoryEvent)) : Nil
      if events.size > @max_events
        raise Error.new(422, "history_too_large", "The archived history has #{events.size} events (limit #{@max_events})")
      end
      bytes = events.sum { |event| event.to_json.bytesize.to_i64 }
      raise Error.new(422, "history_too_large", "The archived history is about #{bytes} bytes (limit #{@max_bytes})") if bytes > @max_bytes
    end

    # The events after `after`, masked, at most `limit` of them and about `MAX_PAGE_BYTES`; the position to continue from when
    # there are more.
    private def events_page(events : Array(HistoryEvent), after : Int64, limit : Int32) : {Array(HistoryEvent), Int64?}
      page = [] of HistoryEvent
      bytes = 0
      more = false
      events.each do |event|
        next if event.seq <= after

        shown = shown(event)
        size = shown.to_json.bytesize
        if page.size >= limit || (!page.empty? && bytes + size > MAX_PAGE_BYTES)
          more = true
          break
        end
        page << shown
        bytes += size
      end
      {page, more ? page.last.seq : nil}
    end

    # The final state without its payloads, whatever the archive kept: the detail is one answer and could be as large as the
    # archive allows a run to be; the events (paged, cut by size, masked) are where an archived run's data is read.
    private def cleared(run : ArchivedRun, state : State) : State
      run.redacted ? state : Redaction.strip_state.call(State.from_json(state.to_json))
    end

    private def shown(event : HistoryEvent) : HistoryEvent
      data = JobPayload.redact(event.data)
      size = data.to_json.bytesize
      data = JSON::Any.new({"$truncated" => JSON::Any.new(size.to_i64)}) if size > MAX_EVENT_BYTES
      HistoryEvent.new(event.type, data, event.step_id, event.attempt, event.ts, event.seq)
    end

    private def summary(raw : ArchiveSummary) : Views::ArchiveSummary
      Views::ArchiveSummary.new(raw.name, raw.def_hash, wire(raw.status), raw.run, raw.root_id, raw.continued_from, raw.continued_to, raw.parent_id,
        raw.started_at, raw.closed_at, raw.events)
    end

    private def throttle(req : Request) : Nil
      if wait = @lookups.attempt(Api.client_network(req.client))
        raise TooManyRequests.new(wait)
      end
    end
  end
end
