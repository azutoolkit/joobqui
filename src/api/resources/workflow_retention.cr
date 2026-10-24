module JoobQUI::Api::Resources
  # Whether and how finished workflows are pruned (`JOOBQUI_WORKFLOW_RETENTION_DAYS`), what the last pass did and, with an
  # archive (`JOOBQUI_WORKFLOW_ARCHIVE_DIR`), what became of the runs that were to be archived first. Read only: the settings
  # belong to the deployment, not to a request.
  class WorkflowRetention
    # The recent failures are this process's (the engine keeps them in memory); the counts are shared through Redis.
    NO_FAILURES = -> { [] of JoobQPro::Workflows::ArchiveFailure }
    # The number of files is a directory listing, so it is read at most this often.
    COUNT_EVERY = 15.seconds

    def initialize(@settings : Retention::Settings, @redis : Redis::PooledClient, @archive : WorkflowArchive? = nil,
                   @failures : -> Array(JoobQPro::Workflows::ArchiveFailure) = NO_FAILURES)
      @files = Metrics::Memo(Int32?).new(COUNT_EVERY) { @archive.try { |archive| files(archive) } }
    end

    def routes(router : Router) : Nil
      router.get("/workflow-retention", summary: "Whether finished workflows are pruned, and what the last pass removed", returns: OpenApi.of(Views::WorkflowRetention)) { |_| Response.ok(show) }
    end

    private def show : Views::WorkflowRetention
      keep = @settings.workflows_after
      last, total = Retention.workflow_pass(@redis)
      Views::WorkflowRetention.new(!keep.nil?, keep.try(&.total_days.to_i), @settings.batch, @settings.every.total_minutes.to_i, last, total, archive_status)
    end

    private def archive_status : Views::ArchiveStatus?
      archive = @archive || return
      archived, failed = Retention.archive_pass(@redis)
      recent = @failures.call.map do |failure|
        # The engine's wording can quote the file it could not write: the server's directory is not for the browser.
        Views::ArchiveFailure.new(Api.clean(failure.run_id, 512), Api.clean(JobPayload.redact_text(failure.message.gsub(archive.dir, "<archive>")), 300), failure.at)
      end
      Views::ArchiveStatus.new(true, archive.redacted?, archive.max_runs, archive.max_bytes, @files.call, archived, failed, recent)
    end

    # nil when the directory cannot be listed (the page is still worth showing).
    private def files(archive : WorkflowArchive) : Int32?
      archive.archive.count
    rescue File::Error | IO::Error
      nil
    end
  end
end
