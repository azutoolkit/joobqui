module JoobQUI::Api::Views
  # Where a run came from when a workflow schedule started it.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record WorkflowOrigin, schedule_id : String?, scheduled_at : Int64?, trigger : String? do
    include JSON::Serializable
  end

  # One update of a run, as the history recorded it. `input` and `result` are masked.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record WorkflowUpdate, id : String, name : String, status : String, input : JSON::Any, result : JSON::Any,
    error : StepError?, reason : String?, message : String?, accepted_at : Int64?, closed_at : Int64? do
    include JSON::Serializable
  end

  # What `POST /workflows/:id/updates/:name` answers. `accepted` means no answer yet.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record UpdateOutcome, update_id : String, name : String, status : String, result : JSON::Any?, error : StepError?,
    reason : String?, message : String? do
    include JSON::Serializable
  end

  # A page of a search by attribute: `matched` counts what the engine found among the candidates it looked at.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record WorkflowSearchPage, items : Array(WorkflowSummary), next_cursor : String?, matched : Int64, truncated : Bool do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record RunLink, id : String, run : Int32, status : String, started_at : Int64, closed_at : Int64?, current : Bool do
    include JSON::Serializable
  end

  record Runs, items : Array(RunLink), truncated : Bool do
    include JSON::Serializable
  end

  record AttributeItem, name : String, type : String, system : Bool, masked : Bool do
    include JSON::Serializable
  end

  record AttributeLimits, max_per_workflow : Int32, max_registered : Int32, max_keyword_bytes : Int32, max_conditions : Int32,
    max_scan : Int32 do
    include JSON::Serializable
  end

  record AttributeSchema, items : Array(AttributeItem), limits : AttributeLimits do
    include JSON::Serializable
  end

  record AttributesChanged, id : String, attributes : Hash(String, JSON::Any) do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record ReplayDivergence, index : Int32, seq : Int64, kind : String, reason : String, recorded : JoobQPro::Workflows::HistoryEvent?,
    expected : JoobQPro::Workflows::HistoryEvent? do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record ReplayView, ok : Bool, events : Int32, status : String, divergence : ReplayDivergence? do
    include JSON::Serializable
  end

  record MigrationView, migrated : Bool, from : String, to : String, replay : ReplayView do
    include JSON::Serializable
  end

  # A workflow schedule with what the scheduler knows about it.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record WorkflowSchedule, id : String, workflow : String, status : String, cron : String?, interval_ms : Int64?, timezone : String,
    overlap : String, catchup_window_ms : Int64, jitter_ms : Int64, max_runs : Int64?, start_at : Int64?, end_at : Int64?,
    paused : Bool, input : JSON::Any, search_attributes : Hash(String, JSON::Any), note : String?, created_at : Int64,
    updated_at : Int64, next_run : Int64?, upcoming : Array(Int64), last_run : Int64?, last_started_at : Int64?,
    last_workflow_id : String?, last_outcome : String?, running_workflow_id : String?, runs : Int64, skipped : Int64,
    missed : Int64, buffered : Int64?, completed : Bool do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record ScheduleTriggered, outcome : String, workflow_id : String? do
    include JSON::Serializable
  end

  # `runs` are the runs this call started; `existing` fire times already had their run (not started again) and `skipped` were
  # left out by the overlap policy.
  record ScheduleBackfilled, from : Int64, to : Int64, count : Int32, runs : Array(String), existing : Int32, skipped : Int32 do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record SchedulerStatus, in_process : Bool, leader_alive : Bool, lease_ms_left : Int64? do
    include JSON::Serializable
  end

  record RetentionRun, at : Int64, removed : Int64 do
    include JSON::Serializable
  end

  # A workflow name a run can be started under (`GET /workflow-definitions`).
  record WorkflowDefinitionName, name : String do
    include JSON::Serializable
  end

  # A page of the names that match: `total` counts all the matches, `truncated` says the engine holds more names than the
  # server lists.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record WorkflowDefinitionPage, items : Array(WorkflowDefinitionName), next_cursor : String?, total : Int32, truncated : Bool do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record WorkflowRetention, enabled : Bool, days : Int32?, batch : Int32, interval_minutes : Int32, last_run : RetentionRun?,
    total_removed : Int64, archive : ArchiveStatus? = nil do
    include JSON::Serializable
  end
end
