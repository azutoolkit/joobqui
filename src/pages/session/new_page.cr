module JoobQUI
  class Session::NewPage
    include Response
    include Templates::Renderable

    def render
      view
    end
  end
end
