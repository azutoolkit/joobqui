module JoobQUI
  class Failed::IndexPage
    include Response
    include Templates::Renderable
3
    @remove = false # Do not remove the job from the dead set
    @queue_name : String = "joobq:failed_jobs"

    def render
      view data: {failed: failed}
    end

    private def failed
      JoobQ.store.list_sorted_set_jobs(
        set_name: @queue_name,
        page_size: 1000).map do |job|
        JSON.parse(job)
      end
    end
  end
end
