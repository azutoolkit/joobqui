module JoobQUI
  class Dashboard::IndexPage
    include Response
    include Templates::Renderable

    def render
      view data: {
        stats: JoobQ.statistics,
      }
    end
  end
end
