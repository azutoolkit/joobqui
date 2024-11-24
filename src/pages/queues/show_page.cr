module JoobQUI
  class Queues::ShowPage
    include Response
    include Templates::Renderable

    @queue : JoobQ::BaseQueue

    def initialize(@queue_name : String, @page : Int32 = 1, @per_page : Int32 = 200)
      @queue =  JoobQ[@queue_name]
    end

    def render
      view data: {
        queue_name: @queue_name,
        info: @queue.info,
        jobs: jobs,
      }
    end

    private def jobs
      @queue.jobs(@page, @per_page).map do |job|
        JSON.parse(job)
      end
    end
  end
end
