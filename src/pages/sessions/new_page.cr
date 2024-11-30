module JoobQUI
  class Sessions::NewPage
    include Response
    include Templates::Renderable

    def render
      view
    end
  end
end
