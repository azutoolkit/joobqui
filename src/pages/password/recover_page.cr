module JoobQUI
  struct Password::RecoverPage
    include Response
    include Templates::Renderable

    def render
      view
    end
  end
end
