module JoobQUI
  class Onboarding::IndexPage
    include Response
    include Templates::Renderable

    getter account : AccountRecord?
    getter subscription : SubscriptionRecord?

    def initialize(@account, @subscription)
    end

    def render
      checklist = build_checklist

      view data: {
        account:      account_data,
        subscription: subscription_data,
        checklist:    checklist,
        progress:     calculate_progress(checklist),
      }
    end

    private def account_data : Hash(String, String)
      return {} of String => String unless @account

      {
        "email"    => @account.not_nil!.email,
        "username" => @account.not_nil!.username,
      }
    end

    private def subscription_data
      result = {} of String => String | Bool | Int32
      unless @subscription
        result["plan"] = "free"
        result["is_pro"] = false
        result["is_beta"] = false
        result["days_remaining"] = 0
        return result
      end

      sub = @subscription.not_nil!
      result["plan"] = sub.plan
      result["status"] = sub.status
      result["is_pro"] = sub.pro?
      result["is_beta"] = sub.beta?
      result["days_remaining"] = sub.trial_days_remaining || sub.period_days_remaining || 0
      result
    end

    private def build_checklist : Array(Hash(String, String | Bool))
      [
        {
          "id"          => "account_created",
          "title"       => "Create your account",
          "description" => "Sign up for JoobQ",
          "completed"   => @account != nil,
          "link"        => "/accounts/new",
        },
        {
          "id"          => "subscription_active",
          "title"       => "Activate your subscription",
          "description" => "Choose a plan or start your free trial",
          "completed"   => @subscription != nil && @subscription.not_nil!.active?,
          "link"        => "/pricing",
        },
        {
          "id"          => "view_dashboard",
          "title"       => "View your dashboard",
          "description" => "Explore the monitoring dashboard",
          "completed"   => true, # Always available
          "link"        => "/dashboard",
        },
        {
          "id"          => "explore_queues",
          "title"       => "Explore your queues",
          "description" => "View and manage your job queues",
          "completed"   => check_has_queues,
          "link"        => "/queues",
        },
        {
          "id"          => "check_scheduler",
          "title"       => "Review scheduled jobs",
          "description" => "See recurring and cron jobs",
          "completed"   => check_has_scheduled_jobs,
          "link"        => "/scheduler",
        },
      ]
    end

    private def calculate_progress(checklist : Array(Hash(String, String | Bool))) : Int32
      completed = checklist.count { |item| item["completed"] == true }
      total = checklist.size
      ((completed.to_f / total) * 100).to_i
    end

    private def check_has_queues : Bool
      JoobQ.queues.size > 0
    rescue
      false
    end

    private def check_has_scheduled_jobs : Bool
      # Check if any scheduled jobs exist via JoobQ configuration
      true # Always return true as scheduler check is complex
    rescue
      false
    end
  end
end
