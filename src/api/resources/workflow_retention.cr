module JoobQUI::Api::Resources
  # Whether and how finished workflows are pruned (`JOOBQUI_WORKFLOW_RETENTION_DAYS`), what the last pass did and, with an
  # archive (`JOOBQUI_WORKFLOW_ARCHIVE_DIR`), what became of the runs that were to be archived first. Read only: the settings
  # belong to the deployment, not to a request.
  #
  # The archive figures and the list of runs left unarchived are what the instance that last held the retention lease wrote to
  # Redis, so every instance answers the same; the settings and the file count are this instance's own.
  class WorkflowRetention
    # The number of files is a directory listing, so it is read at most this often.
    COUNT_EVERY = 15.seconds

    def initialize(@settings : Retention::Settings, @redis : ::Redis::PooledClient, @archive : WorkflowArchive? = nil)
      @files = Metrics::Memo(Int32?).new(COUNT_EVERY) { @archive.try { |archive| files(archive) } }
    end

    def routes(router : Router) : Nil
      router.get("/workflow-retention", summary: "Whether finished workflows are pruned, and what the last pass removed", returns: OpenApi.of(Views::WorkflowRetention)) { |req| Endpoint.serve(Endpoints::WorkflowRetention::ShowEndpoint.new(self), req) }
    end

    def show : Views::WorkflowRetention
      keep = @settings.workflows_after
      last, total = Retention.workflow_pass(@redis)
      Views::WorkflowRetention.new(!keep.nil?, keep.try(&.total_days.to_i), @settings.batch, @settings.every.total_minutes.to_i, last, total, archive_status)
    end

    # Present when this instance has an archive or any instance has said it has one.
    private def archive_status : Views::ArchiveStatus?
      pass = Retention.archive_pass(@redis)
      archive = @archive
      return unless archive || pass.cluster

      Views::ArchiveStatus.new(!archive.nil?, !archive.nil?, pass.cluster || !archive.nil?, archive.try(&.redacted?), archive.try(&.max_runs),
        archive.try(&.max_bytes), archive.try { @files.call }, pass.archived, pass.failures, pass.recent, pass.skipped)
    end

    # nil when the directory cannot be listed (the page is still worth showing).
    private def files(archive : WorkflowArchive) : Int32?
      archive.archive.count
    rescue File::Error | IO::Error
      nil
    end
  end
end
