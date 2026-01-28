module JoobQUI
  class Legal::TermsPage
    include Response
    include Templates::Renderable

    def render
      view data: {
        last_updated: "January 2026",
      }
    end
  end
end
