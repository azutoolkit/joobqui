module JoobQUI
  class Main::IndexPage
    include Response
    include Templates::Renderable

    def render
      view
    end
  end
end
