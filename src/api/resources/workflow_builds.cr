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
        errors: [422, 429], query: {"workflow" => "A workflow name or *: its current set is listed first and marked current"}) { |req| list(req) }
      router.get("/workflow-builds/pinned", summary: "How many open runs are pinned to each build set", returns: OpenApi.of(Views::Items(Views::PinnedBuild)),
        errors: [429], description: "Only sets that still hold runs. Drain a set, then stop its workers.") { |req| pinned(req) }
      router.post("/workflow-builds/:build/promote", role: Role::Admin, summary: "Start new runs of a workflow on a build", returns: OpenApi.of(Views::BuildPromoted),
        errors: [404, 422], description: "Runs already open keep their pin. Upgrade every process before the first promote: older ones cannot read the re-pin event.",
        body: OpenApi.object({"workflow" => {type: "string", description: "A registered workflow name, or * for every workflow without a default"}}, required: ["workflow"])) { |req| promote(req) }
      router.post("/workflow-builds/:build/retire", role: Role::Admin, summary: "Retire a build for good", status: 204, errors: [404, 409],
        description: "Refused (409 build_in_use) while the build is the last of its set and the set is some workflow's default or has pinned runs, unless force. Cannot be undone.",
        body: OpenApi.object({"force" => {type: "boolean"}})) { |req| retire(req) }
      router.post("/workflow-builds/:build/repin", role: Role::Admin, summary: "Move the open runs pinned to a build set onto another build", returns: OpenApi.of(Views::BuildDrained),
        errors: [422, 429], description: "Moves at most limit runs (up to #{MAX_DRAIN}); call again while remaining is above 0. Without to, each run goes to its workflow's default build.",
        body: OpenApi.object({"to" => {type: "string"}, "limit" => {type: "integer", minimum: 1, maximum: MAX_DRAIN}})) { |req| drain(req) }
      router.post("/workflows/:id/repin", role: Role::Admin, summary: "Pin an open run to another build", returns: OpenApi.of(Views::RunRepinned), errors: [404, 409, 422, 429],
        description: "The chain's open run is the one that moves. Without build, the workflow's default build; with cascade the children it waits for move too.",
        body: OpenApi.object({"build" => {type: "string"}, "cascade" => {type: "boolean"}})) { |req| repin(req) }
    end

    private def list(req : Request) : Response
      throttle(req)
      workflow = req.text("workflow")
      raise Invalid.new("workflow must be a workflow name or *") if workflow && !(workflow == BuildIds::ANY || Definition.valid_id?(workflow))

      sets = EngineErrors.translate { @client.build_ids(workflow) }
      items = sets.first(MAX_SETS).map do |info|
        Views::BuildSet.new(info.set, info.builds, info.default_for, info.current, info.pinned, info.workers, info.backlog, info.stalled?)
      end
      Response.ok(Views::BuildSets.new(items, sets.size > MAX_SETS))
    end

    private def pinned(req : Request) : Response
      throttle(req)
      counts = EngineErrors.translate { @client.pinned_counts }
      items = counts.map { |set, count| Views::PinnedBuild.new(set, count) }.sort_by! { |item| {-item.pinned, item.set} }
      Response.ok(Views::Items(Views::PinnedBuild).new(items.first(MAX_SETS)))
    end

    private def promote(req : Request) : Response
      build = req.params["build"]
      workflow = req.string("workflow")
      req.audit("workflow_build.promote", Api.clean(build, 80), "workflow #{Api.clean(workflow, 100)}")
      unless workflow == BuildIds::ANY || (Definition.valid_id?(workflow) && @store.latest_definition(workflow))
        raise Invalid.new("Workflow #{Api.clean(workflow, 100).inspect} is not registered")
      end

      set = EngineErrors.translate { @client.promote_build(workflow, build) }
      Response.ok(Views::BuildPromoted.new(build, set, workflow))
    end

    private def retire(req : Request) : Response
      build = req.params["build"]
      force = flag(req.object, "force")
      req.audit("workflow_build.retire", Api.clean(build, 80), force ? "force" : nil, critical: true)
      EngineErrors.translate { @client.retire_build(build, force) }
      Response.no_content
    end

    private def drain(req : Request) : Response
      from = req.params["build"]
      raise Invalid.new("build is not a build id") unless BuildIds.valid?(from)

      body = req.object
      to = req.optional_string("to")
      limit = limit_of(body["limit"]?)
      note = req.audit("workflow_build.repin", Api.clean(from, 80), to ? "to #{Api.clean(to, 80)}" : "to each workflow's default")
      known(to)
      moved = @draining.hold(5) { EngineErrors.translate { @client.repin_pinned(from, to, limit) } }
      note.detail = "#{note.detail}, moved #{moved}"
      set = @client.builds.set_of(from) || from
      Response.ok(Views::BuildDrained.new(from, to, moved, EngineErrors.translate { @client.builds.pinned(set) }))
    end

    private def repin(req : Request) : Response
      id = req.params["id"]
      body = req.object
      build = req.optional_string("build")
      cascade = flag(body, "cascade")
      detail = "#{build ? "to #{Api.clean(build, 80)}" : "to default"}#{cascade ? ", cascade" : ""}"
      req.audit("workflow.repin", Api.clean(id, 200), detail)
      run = EngineErrors.translate { @client.current_run(id) }
      state = EngineErrors.translate { @client.describe(run) }
      raise Conflict.new("The workflow has already finished") if state.closed?

      known(build)
      moved = if cascade
                @cascading.hold(2) { EngineErrors.translate { @client.repin(run, build, true) } }
              else
                EngineErrors.translate { @client.repin(run, build, false) }
              end
      Response.ok(Views::RunRepinned.new(run, moved, @presenter.pin(EngineErrors.translate { @client.describe(run) })))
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

    private def flag(body : Hash(String, JSON::Any), key : String) : Bool
      value = body[key]?
      return false if value.nil? || value.raw.nil?

      value.as_bool? || raise Invalid.new("#{key} must be true or false")
    end
  end
end
