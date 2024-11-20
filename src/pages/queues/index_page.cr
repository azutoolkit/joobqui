module JoobQUI
  class Queues::IndexPage
    include Response
    include Templates::Renderable

    def render
      view data: {
        stats: JoobQ.statistics,
      }
    end
  end
end
