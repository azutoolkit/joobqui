module JoobQUI
  class Queues::IndexPage
    include Response
    include Templates::Renderable

    def render
      view data: {
        queues: JoobQ::QueueMetrics.instance.all_queue_metrics,
        stats: JoobQ.statistics,
      }
    end
  end
end
