module JoobQUI
  class Account::NewPage
    include Response
    include Templates::Renderable

    def render
      view
    end
  end
end
