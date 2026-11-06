module JoobQUI::Api
  # Pushes the orchestration task of a code-first SDK workflow onto its `task_queue`, so an SDK worker receives a run
  # and executes its steps. The gateway does this for a run started through `POST /sdk/workflows`; the schedule path
  # does it for a run the engine's scheduler (or an operator's trigger/backfill) started, which otherwise sits on the
  # reserved `execute` step forever because nothing ever handed the worker the task.
  #
  # `push` is idempotent per run id (a short-lived marker), so the same run is never enqueued twice however many
  # instances tick the scheduler or retry.
  class SdkWorkflowTasks
    MARKER_PREFIX = "joobqui:sdk:wf_task:"
    MARKER_TTL_MS = 86_400_000_i64 # a day: long enough that a retry of the same fire time never double-pushes

    def initialize(@redis : ::Redis::PooledClient, @notifier : SdkNotify, @blueprints : SdkBlueprints)
    end

    # Pushes the orchestration task for `run_id` of workflow `name` onto `task_queue` (the same document shape a
    # gateway `POST /sdk/workflows` enqueues). Returns true when it pushed, false when it had already been pushed.
    def push(run_id : String, name : String, input : JSON::Any, context : Hash(String, JSON::Any), task_queue : String) : Bool
      return false unless @redis.set(MARKER_PREFIX + run_id, "1", px: MARKER_TTL_MS, nx: true)
      task_doc = {
        "jid"         => JSON::Any.new(run_id),
        "kind"        => JSON::Any.new("workflow"),
        "queue"       => JSON::Any.new(task_queue),
        "type"        => JSON::Any.new(name),
        "workflow_id" => JSON::Any.new(run_id),
        "payload"     => input,
        "context"     => JSON::Any.new(context),
        "status"      => JSON::Any.new("enqueued"),
        "retries"     => JSON::Any.new(3_i64),
        "max_retries" => JSON::Any.new(3_i64),
        "enqueued_at" => JSON::Any.new(Time.utc.to_unix_ms),
        "expires"     => JSON::Any.new(JoobQ.config.expires.from_now.to_unix_ms),
      }
      @redis.rpush(task_queue, JSON::Any.new(task_doc).to_json)
      @notifier.notify(task_queue)
      true
    end

    # The task queue a scheduled run of `definition` should be orchestrated on: the blueprint's `task_queue` when the
    # definition is an SDK stand-in with a registered blueprint, else the default "workflows".
    def task_queue_for(definition : JoobQPro::Workflows::Definition) : String
      @blueprints.task_queue(definition.name, definition.hash_id) || "workflows"
    end
  end

  # A workflow client that, after it starts (creates) a run of a code-first SDK workflow, hands the orchestration task
  # to an SDK worker. Used for the engine's schedules so a scheduled SDK workflow actually reaches a worker; the
  # gateway keeps starting its own `POST /sdk/workflows` runs directly (different, non-`sched-` ids), so there is no
  # double push.
  class SdkScheduleClient < JoobQPro::Workflows::Client
    def initialize(@wf_store : JoobQPro::Workflows::Store, @tasks : SdkWorkflowTasks,
                   definitions : JoobQPro::Workflows::DefinitionCache? = nil, archive : JoobQPro::Workflows::Archive? = nil)
      super(@wf_store, definitions, archive)
    end

    def try_start(name : String, input = nil, id : String = UUID.random.to_s, search_attributes = nil,
                  schedule : JSON::Any? = nil, now : Int64 = Time.utc.to_unix_ms, build : String? = nil) : {String, Bool}
      run_id, created = super
      start_sdk_task(run_id, name, input) if created
      {run_id, created}
    end

    private def start_sdk_task(run_id : String, name : String, input) : Nil
      definition = @wf_store.latest_definition(name)
      return unless definition && Resources::SdkGateway.stand_in?(definition)
      @tasks.push(run_id, name, JSON.parse(input.to_json), {} of String => JSON::Any, @tasks.task_queue_for(definition))
    rescue ex
      ::Log.for("joobqui.sdk_gateway").warn(exception: ex) { "Could not hand a scheduled SDK workflow run to a worker" }
    end
  end
end
