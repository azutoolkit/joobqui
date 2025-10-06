module JoobQUI
  class Sessions::NewPage
    include Response
    include Templates::Renderable

    getter redirect_to : String

    def initialize(@redirect_to : String = "/dashboard")
    end

    def render
      view
    end
  end
end
