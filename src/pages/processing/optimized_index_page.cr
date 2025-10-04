module JoobQUI
  class Processing::OptimizedIndexPage
    include Response
    include Templates::Renderable

    def render
      # For the optimized page, we only need minimal data since most content is loaded via AJAX
      view data: {
        page_title:   "Processing - Optimized",
        initial_data: {} of String => JSON::Any,
      }
    end
  end
end
