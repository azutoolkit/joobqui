module JoobQUI
  class Feedback::Index
    include Endpoint(Request, IndexPage)
    get "/feedback"

    def call : IndexPage
      session = JoobQUI.session.current_session
      unless session.authenticated?
        redirect to: "/sessions/new?redirect_to=/feedback", status: 302
        return IndexPage.new(nil)
      end

      user_id = session.user_id
      feedback_list = user_id ? FeedbackRecord.find_by_account(user_id) : [] of FeedbackRecord

      IndexPage.new(feedback_list)
    end
  end

  class Feedback::CreateRequest
    include Azu::Request

    getter category : String
    getter message : String

    validate category, message: "Category is required.", presence: true
    validate message, message: "Message is required.", presence: true
  end

  class Feedback::Create
    include Endpoint(CreateRequest, Response)
    post "/feedback"

    def call : Response
      session = JoobQUI.session.current_session
      unless session.authenticated?
        return redirect to: "/sessions/new?redirect_to=/feedback", status: 302
      end

      user_id = session.user_id
      unless user_id
        return redirect to: "/feedback", status: 302
      end

      # Validate category
      valid_categories = [
        FeedbackRecord::CATEGORY_BUG,
        FeedbackRecord::CATEGORY_FEATURE,
        FeedbackRecord::CATEGORY_QUESTION,
        FeedbackRecord::CATEGORY_GENERAL,
      ]

      category = create_request.category
      category = FeedbackRecord::CATEGORY_GENERAL unless valid_categories.includes?(category)

      # Create feedback record
      feedback = FeedbackRecord.new(user_id, category, create_request.message)
      feedback.save

      Log.info { "Feedback submitted: #{category} from account #{user_id}" }

      redirect to: "/feedback?success=true", status: 302
    rescue ex
      Log.error { "Feedback creation failed: #{ex.message}" }
      redirect to: "/feedback?error=true", status: 302
    end
  end
end
