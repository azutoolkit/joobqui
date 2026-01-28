module JoobQUI
  class Feedback::IndexPage
    include Response
    include Templates::Renderable

    getter feedback_list : Array(FeedbackRecord)

    def initialize(feedback_list : Array(FeedbackRecord)?)
      @feedback_list = feedback_list || [] of FeedbackRecord
    end

    def render
      view data: {
        feedback_list: format_feedback_list,
        categories:    [
          {id: FeedbackRecord::CATEGORY_BUG, label: "Bug Report"},
          {id: FeedbackRecord::CATEGORY_FEATURE, label: "Feature Request"},
          {id: FeedbackRecord::CATEGORY_QUESTION, label: "Question"},
          {id: FeedbackRecord::CATEGORY_GENERAL, label: "General Feedback"},
        ],
      }
    end

    private def format_feedback_list : Array(Hash(String, String))
      @feedback_list.map do |feedback|
        {
          "id"         => feedback.id.to_s,
          "category"   => feedback.category,
          "message"    => feedback.message,
          "status"     => feedback.status,
          "created_at" => feedback.created_at.to_s("%Y-%m-%d %H:%M"),
        }
      end
    end
  end
end
