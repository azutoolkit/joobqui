module JoobQUI
  class Session::CreatePage
    include Response
    include Templates::Renderable

    def render
      view
    end
  end
end
