module JoobQUI
  class Queues::ShowPage
    include Response
    include Templates::Renderable

    @queue : JoobQ::BaseQueue
    @queue_details : Hash(String, String | Hash(String, Float64 | Int64))

    def initialize(@queue_name : String, @page : Int32 = 1, @per_page : Int32 = 200)
      @queue = JoobQ[@queue_name]
      @queue_details = JoobQ::QueueMetrics.instance.queue_metrics(@queue_name)
    end

    def render
      view data: {
        queue_name: @queue_name,
        started_at: @queue_details["started_at"],
        status:     @queue_details["status"],
        job_type:   @queue_details["job_type"],
        info:       @queue_details["stats"],
        throttle:   @queue.throttle_limit,
        jobs:       jobs,
      }
    end

    private def jobs
      @queue.jobs(@page, @per_page).map do |job|
        JSON.parse(job)
      end
    end
  end
end
