module JoobQUI
  class Logs::IndexPage
    include Response
    include Templates::Renderable

    # Todo Read the last 100 logs entries from Redis?
    def render
      view
    end
  end
end
