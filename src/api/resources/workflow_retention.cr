module JoobQUI::Api::Resources
  # Whether and how finished workflows are pruned (`JOOBQUI_WORKFLOW_RETENTION_DAYS`), and what the last pass did. Read
  # only: the setting belongs to the deployment, not to a request.
  class WorkflowRetention
    def initialize(@settings : Retention::Settings, @redis : Redis::PooledClient)
    end

    def routes(router : Router) : Nil
      router.get("/workflow-retention", summary: "Whether finished workflows are pruned, and what the last pass removed", returns: OpenApi.of(Views::WorkflowRetention)) { |_| Response.ok(show) }
    end

    private def show : Views::WorkflowRetention
      keep = @settings.workflows_after
      last, total = Retention.workflow_pass(@redis)
      Views::WorkflowRetention.new(!keep.nil?, keep.try(&.total_days.to_i), @settings.batch, @settings.every.total_minutes.to_i, last, total)
    end
  end
end
