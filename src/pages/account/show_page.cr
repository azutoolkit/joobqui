module JoobQUI
  class Account::ShowPage
    include Response
    include Templates::Renderable

    def render
      view
    end
  end
end
