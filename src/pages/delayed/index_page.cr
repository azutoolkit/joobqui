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
      JoobQ.store.fetch_due_jobs(
          current_time: 1.hour.from_now,
          delay_set: @queue_name,
          remove: @remove).map do |job|
        JSON.parse(job)
      end
    end
  end
end
