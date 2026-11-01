module JoobQUI::Api::Resources
  # Worker build ids: which compatibility sets exist, what is pinned to them, which build new runs of a workflow start on,
  # retiring a build and moving runs between builds (a run is pinned to the build set it started on, and only the workers of
  # that set run its activities).
  #
  # Reading is for viewers. Everything that changes where work goes is admin only: promote and retire decide it for every new
  # run, and a re-pin is the operator's statement that the target build can carry the run's history, which the engine does not
  # check (a wrong one makes the run fail or wait). Starting a single run on a chosen build is `POST /workflows` (operator).
  # The audit rows hold build ids, workflow names and run ids, never inputs.
  #
  # Rolling deploys: a process from before build ids cannot read the `build_pinned` event, so every process must be upgraded
  # before the first promote or re-pin.
  #
  # Bounds: the list shows at most `MAX_SETS` sets and is limited to `LOOKUPS` calls a minute per client; a bulk re-pin moves at
  # most `MAX_DRAIN` runs and one runs at a time; a cascading re-pin of one run is limited to `MAX_CASCADES` at once.
  class WorkflowBuilds
    include JoobQPro::Workflows

    MAX_SETS      = 100
    LOOKUPS       =  60 # a client may read the sets this often a minute
    DEFAULT_DRAIN = 100
    MAX_DRAIN     = 200
    MAX_CASCADES  =   2

    def initialize(@client : Client, @store : Store, @presenter : WorkflowPresenter,
                   @lookups : LoginThrottle = LoginThrottle.shared("workflow-builds", LOOKUPS, 1.minute),
                   @draining : Gate = Gate.new(1), @cascading : Gate = Gate.new(MAX_CASCADES))
    end

    def routes(router : Router) : Nil
      router.get("/workflow-builds", summary: "The worker build sets, what is pinned to each and whether workers are alive", returns: OpenApi.of(Views::BuildSets),
        errors: [422, 429], query: {"workflow" => "A workflow name or *: its current set is listed first and marked current"}) { |req| Endpoint.serve(Endpoints::WorkflowBuilds::ListEndpoint.new(self), req) }
      router.get("/workflow-builds/pinned", summary: "How many open runs are pinned to each build set", returns: OpenApi.of(Views::Items(Views::PinnedBuild)),
        errors: [429], description: "Only sets that still hold runs. Drain a set, then stop its workers.") { |req| Endpoint.serve(Endpoints::WorkflowBuilds::PinnedEndpoint.new(self), req) }
      router.post("/workflow-builds/:build/promote", role: Role::Admin, summary: "Start new runs of a workflow on a build", returns: OpenApi.of(Views::BuildPromoted),
        errors: [404, 422], description: "Runs already open keep their pin. Upgrade every process before the first promote: older ones cannot read the re-pin event.",
        body: OpenApi.object({"workflow" => {type: "string", description: "A registered workflow name, or * for every workflow without a default"}}, required: ["workflow"])) { |req| Endpoint.serve(Endpoints::WorkflowBuilds::PromoteEndpoint.new(self), req) }
      router.post("/workflow-builds/:build/retire", role: Role::Admin, summary: "Retire a build for good", status: 204, errors: [404, 409, 422],
        description: "Refused (409 build_in_use) while the build is the last of its set and the set is some workflow's default or has pinned runs, unless force. Cannot be undone.",
        body: OpenApi.object({"force" => {type: "boolean"}})) { |req| Endpoint.serve(Endpoints::WorkflowBuilds::RetireEndpoint.new(self), req) }
      router.post("/workflow-builds/:build/repin", role: Role::Admin, summary: "Move the open runs pinned to a build set onto another build", returns: OpenApi.of(Views::BuildDrained),
        errors: [422, 429], description: "Moves at most limit runs (up to #{MAX_DRAIN}). skipped counts runs that stayed (their workflow has no default build); call again only while moved is above 0. Without to, each run goes to its workflow's default build.",
        body: OpenApi.object({"to" => {type: "string"}, "limit" => {type: "integer", minimum: 1, maximum: MAX_DRAIN}})) { |req| Endpoint.serve(Endpoints::WorkflowBuilds::DrainEndpoint.new(self), req) }
      router.post("/workflows/:id/repin", role: Role::Admin, summary: "Pin an open run to another build", returns: OpenApi.of(Views::RunRepinned), errors: [404, 409, 422, 429],
        description: "The chain's open run is the one that moves. Without build, the workflow's default build; with cascade the children it waits for move too.",
        body: OpenApi.object({"build" => {type: "string"}, "cascade" => {type: "boolean"}})) { |req| Endpoint.serve(Endpoints::WorkflowBuilds::RepinEndpoint.new(self), req) }
    end

    def list(req : Request) : Views::BuildSets
      throttle(req)
      workflow = req.text("workflow")
      raise Invalid.new("workflow must be a workflow name or *") if workflow && !(workflow == BuildIds::ANY || Definition.valid_id?(workflow))

      # The engine reads every set (four reads of Redis each) before it answers: the work is bounded by the builds that were ever
      # deployed and not yet drained, not by this cut. The workflow's current set comes first, then the newest builds.
      sets = EngineErrors.translate { @client.build_ids(workflow) }
      current, rest = sets.partition(&.current)
      items = (current + rest.reverse).first(MAX_SETS).map do |info|
        Views::BuildSet.new(info.set, info.builds, info.default_for, info.current, info.pinned, info.workers, info.backlog, info.stalled?)
      end
      Views::BuildSets.new(items, sets.size > MAX_SETS)
    end

    def pinned(req : Request) : Views::Items(Views::PinnedBuild)
      throttle(req)
      counts = EngineErrors.translate { @client.pinned_counts }
      items = counts.map { |set, count| Views::PinnedBuild.new(set, count) }.sort_by! { |item| {-item.pinned, item.set} }
      Views::Items(Views::PinnedBuild).new(items.first(MAX_SETS))
    end

    def promote(req : Request, workflow : String) : Views::BuildPromoted
      build = req.params["build"]
      req.audit("workflow_build.promote", shown(build, 80), "workflow #{shown(workflow, 100)}")
      unless workflow == BuildIds::ANY || (Definition.valid_id?(workflow) && @store.latest_definition(workflow))
        raise Invalid.new("Workflow #{Api.clean(workflow, 100).inspect} is not registered")
      end

      set = EngineErrors.translate { @client.promote_build(workflow, build) }
      Views::BuildPromoted.new(build, set, workflow)
    end

    def retire(req : Request, force : Bool) : Nil
      build = req.params["build"]
      req.audit("workflow_build.retire", shown(build, 80), force ? "force" : nil, critical: true)
      EngineErrors.translate { @client.retire_build(build, force) }
    end

    # Refused before the body is read.
    def valid_build!(build : String) : Nil
      raise Invalid.new("build is not a build id") unless BuildIds.valid?(build)
    end

    def drain(req : Request) : Views::BuildDrained
      from = req.params["build"]
      body = req.object
      to = WorkflowBuilds.text_of(body, "to")
      limit = limit_of(body["limit"]?)
      note = req.audit("workflow_build.repin", shown(from, 80), to ? "to #{shown(to, 80)}" : "to each workflow's default")
      known(to)
      moved, skipped = @draining.hold(5) { EngineErrors.translate { drain_set(from, to, limit) } }
      note.detail = "#{note.detail}, moved #{moved}, skipped #{skipped}"
      set = @client.builds.set_of(from) || from
      Views::BuildDrained.new(from, to, moved, skipped, EngineErrors.translate { @client.builds.pinned(set) })
    end

    def repin(req : Request) : Views::RunRepinned
      id = req.params["id"]
      body = req.object
      build = WorkflowBuilds.text_of(body, "build")
      cascade = (req.optional_bool("cascade") || false)
      detail = "#{build ? "to #{shown(build, 80)}" : "to default"}#{cascade ? ", cascade" : ""}"
      req.audit("workflow.repin", shown(id, 200), detail)
      run = EngineErrors.translate { @client.current_run(id) }
      state = EngineErrors.translate { @client.describe(run) }
      raise Conflict.new("The workflow has already finished") if state.closed?

      known(build)
      moved = if cascade
                @cascading.hold(2) { EngineErrors.translate { @client.repin(run, build, true) } }
              else
                EngineErrors.translate { @client.repin(run, build, false) }
              end
      Views::RunRepinned.new(run, moved, @presenter.pin(EngineErrors.translate { @client.describe(run) }))
    end

    # `Client#repin_pinned` without its silence: re-pins up to `limit` of the runs pinned to the set of `from` and counts the ones
    # that stayed (the workflow has no default build to go to, or the run is gone), which that method does not say.
    private def drain_set(from : String, to : String?, limit : Int32) : {Int32, Int32}
      set = @client.builds.set_of(from) || from
      moved = skipped = 0
      @client.builds.pinned_runs(set, limit).each do |run|
        begin
          moved += 1 if @client.repin(run, to)
        rescue BuildError | WorkflowNotFound
          skipped += 1
        end
      end
      {moved, skipped}
    end

    # An optional text field of a body: absent or null is nil, anything but a non-empty string is a bad request (a mistyped value
    # must not quietly mean "the default").
    def self.text_of(body : Hash(String, JSON::Any), key : String) : String?
      value = body[key]?
      return if value.nil? || value.raw.nil?

      value.as_s?.presence || raise Invalid.new("#{key} must be a non-empty string")
    end

    private def shown(text : String, max : Int32) : String
      Api.clean(JobPayload.redact_text(text), max)
    end

    # A build named in a request body that is not registered is a bad request, not a missing resource.
    private def known(build : String?) : Nil
      return unless build

      @client.builds.pin_for(build)
    rescue ex : UnknownBuild
      raise Invalid.new("Build #{Api.clean(build.to_s, 80).inspect} is not registered")
    rescue ex : ArgumentError
      raise Invalid.new("build is not a build id")
    end

    private def limit_of(value : JSON::Any?) : Int32
      return DEFAULT_DRAIN if value.nil? || value.raw.nil?

      count = value.as_i64? || raise Invalid.new("limit must be a whole number")
      raise Invalid.new("limit must be from 1 to #{MAX_DRAIN}") unless count.in?(1_i64..MAX_DRAIN.to_i64)

      count.to_i
    end

    private def throttle(req : Request) : Nil
      if wait = @lookups.attempt(Api.client_network(req.client))
        raise TooManyRequests.new(wait)
      end
    end
  end
end
