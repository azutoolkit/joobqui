module JoobQUI
  class Pricing::SuccessPage
    include Response
    include Templates::Renderable

    getter session_id : String?

    def initialize(@session_id = nil)
    end

    def render
      view data: {
        session_id: @session_id,
      }
    end
  end
end
