module JoobQUI
  class Delayed::IndexPage
    include Response
    include Templates::Renderable

    @remove = false # Do not remove the job from the dead set
    @queue_name : String = "joobq:delayed_jobs"

    def render
      view data: {delayed: delayed}
    end

    private def delayed
      JoobQ.store.list_sorted_set_jobs(@queue_name).map do |job|
        JSON.parse(job)
      end
    end
  end
end
