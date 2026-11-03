module JoobQUI::Api::Views
  # The build a run is pinned to: the compatibility set whose workers may run its activities, and the build that was
  # current when it was pinned.
  record WorkflowBuild, set : String, id : String do
    include JSON::Serializable
  end

  # Whether the workers of a pinned run's set are there: `waiting` is an open run with no worker alive.
  record BuildStatus, workers : Int32, backlog : Int64, waiting : Bool do
    include JSON::Serializable
  end

  # One cancellation scope of a run, from its definition and what the history says happened to it.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record WorkflowScope, id : String, non_cancellable : Bool, timeout_ms : Int64?, status : String, steps : Array(String),
    started_at : Int64?, closed_at : Int64?, cancel_reason : String?, cancel_trigger : String?, compensation_incomplete : Bool,
    failed_compensation : String? do
    include JSON::Serializable
  end

  # A compatibility set as an operator sees it. `stalled`: activities are queued for it and no worker is alive.
  record BuildSet, set : String, builds : Array(String), default_for : Array(String), current : Bool, pinned : Int64,
    workers : Int32, backlog : Int64, stalled : Bool do
    include JSON::Serializable
  end

  record BuildSets, items : Array(BuildSet), truncated : Bool do
    include JSON::Serializable
  end

  record PinnedBuild, set : String, pinned : Int64 do
    include JSON::Serializable
  end

  record BuildPromoted, build : String, set : String, workflow : String do
    include JSON::Serializable
  end

  # What draining a build did: `moved` runs were re-pinned, `remaining` are still pinned to the set.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record BuildDrained, from : String, to : String?, moved : Int32, skipped : Int32, remaining : Int64 do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record RunRepinned, id : String, moved : Bool, build : WorkflowBuild? do
    include JSON::Serializable
  end

  # An archived run in the list: no payloads.
  # `unreadable`: the file's header could not be read, so `id` is only a digest and the run cannot be opened.
  record ArchiveItem, id : String, archived_at : Int64, bytes : Int64, unreadable : Bool = false do
    include JSON::Serializable
  end

  @[JSON::Serializable::Options(emit_nulls: true)]
  record ArchiveSummary, name : String, def_hash : String, status : String, run : Int32, root_id : String,
    continued_from : String?, continued_to : String?, parent_id : String?, started_at : Int64?, closed_at : Int64?,
    events : Int32 do
    include JSON::Serializable
  end

  # An archived run: what was known about it, its final state shaped like a live run's detail (when one was kept) and a
  # page of its events, masked.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record ArchivedRun, id : String, archived_at : Int64, redacted : Bool, summary : ArchiveSummary, detail : WorkflowDetail?,
    events : Array(JoobQPro::Workflows::HistoryEvent), events_total : Int32, next_after_seq : Int64? do
    include JSON::Serializable
  end

  # A run retention left in Redis because it could not archive it.
  record ArchiveFailure, id : String, message : String, at : Int64 do
    include JSON::Serializable
  end

  # The archive as `GET /workflow-retention` reports it. `runs` is the number of files (null when the backend cannot say).
  @[JSON::Serializable::Options(emit_nulls: true)]
  # `configured_here`: this instance has the archive (`enabled` says the same); `configured_cluster`: some instance has recorded
  # that it archives. The settings and `runs` are null when this instance has no archive.
  record ArchiveStatus, enabled : Bool, configured_here : Bool, configured_cluster : Bool, redacted : Bool?, max_runs : Int32?,
    max_bytes : Int64?, runs : Int32?, archived_total : Int64, failures : Int64, recent_failures : Array(ArchiveFailure),
    skipped_passes : Int64 do
    include JSON::Serializable
  end
end
