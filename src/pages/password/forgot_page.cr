module JoobQUI
  struct Password::ForgotPage
    include Response
    include Templates::Renderable

    def render
      view
    end
  end
end
