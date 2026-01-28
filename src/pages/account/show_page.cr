module JoobQUI
  class Account::ShowPage
    include Response
    include Templates::Renderable

    @account_service : AccountService = AccountService.new

    def initialize(@account_id : Int64)
    end

    def render
      view data: load_account_data
    end

    private def load_account_data
      begin
        # Check if user is authenticated and can access this account
        current_session = JoobQUI.session.current_session
        JoobQUI.log.info { "Account show page - current session authenticated: #{current_session.authenticated?}" }
        JoobQUI.log.info { "Account show page - current session user_id: #{current_session.user_id}" }
        JoobQUI.log.info { "Account show page - requested account_id: #{@account_id}" }

        unless current_session.authenticated?
          JoobQUI.log.info { "Account show page - user not authenticated" }
          return {
            account_found: false,
            error:         "Authentication required",
          }
        end

        # For now, users can only view their own account
        # In the future, this could be extended for admin users
        unless current_session.user_id == @account_id
          JoobQUI.log.info { "Account show page - access denied, user_id mismatch" }
          return {
            account_found: false,
            error:         "Access denied - you can only view your own account",
          }
        end

        account = @account_service.find!(@account_id)
        JoobQUI.log.info { "Account show page - account found: #{account.username} (#{account.email})" }

        # Load subscription data
        subscription_info = load_subscription_data(@account_id)

        {
          account_found:         true,
          account_id:            account.id,
          username:              account.username,
          email:                 account.email,
          created_at:            account.created_at,
          updated_at:            account.updated_at,
          created_at_formatted:  account.created_at.to_s("%B %d, %Y"),
          updated_at_formatted:  account.updated_at.to_s("%B %d, %Y"),
          member_since:          account.created_at.to_s("%B %Y"),
          active:                account.active,
          gravatar_url:          generate_gravatar_url(account.email),
          has_subscription:      subscription_info[:has_subscription],
          plan:                  subscription_info[:plan],
          plan_label:            subscription_info[:plan_label],
          subscription_status:   subscription_info[:status],
          status_label:          subscription_info[:status_label],
          is_pro:                subscription_info[:is_pro],
          is_beta:               subscription_info[:is_beta],
          trial_days_remaining:  subscription_info[:trial_days_remaining],
          period_end_formatted:  subscription_info[:period_end_formatted],
          has_stripe_customer:   subscription_info[:has_stripe_customer],
        }
      rescue e : Exception
        JoobQUI.log.error { "Account show page - exception: #{e.message}" }
        {
          account_found: false,
          error:         "Account not found or access denied",
        }
      end
    end

    private def load_subscription_data(account_id : Int64)
      subscription = SubscriptionRecord.find_by_account(account_id)

      if subscription
        {
          has_subscription:      true,
          plan:                  subscription.plan,
          plan_label:            plan_display_label(subscription.plan),
          status:                subscription.status,
          status_label:          status_display_label(subscription.status),
          is_pro:                subscription.pro?,
          is_beta:               subscription.beta?,
          trial_days_remaining:  subscription.trial_days_remaining,
          period_end_formatted:  subscription.current_period_end.try(&.to_s("%B %d, %Y")),
          has_stripe_customer:   !subscription.stripe_customer_id.empty?,
        }
      else
        {
          has_subscription:      false,
          plan:                  "free",
          plan_label:            "Free Plan",
          status:                "none",
          status_label:          "No Subscription",
          is_pro:                false,
          is_beta:               false,
          trial_days_remaining:  nil,
          period_end_formatted:  nil,
          has_stripe_customer:   false,
        }
      end
    end

    private def plan_display_label(plan : String) : String
      case plan
      when "free"       then "Free Plan"
      when "team"       then "Team Plan"
      when "enterprise" then "Enterprise Plan"
      else "Unknown Plan"
      end
    end

    private def status_display_label(status : String) : String
      case status
      when "active"   then "Active"
      when "trialing" then "Trial"
      when "past_due" then "Past Due"
      when "canceled" then "Canceled"
      when "unpaid"   then "Unpaid"
      else "Unknown"
      end
    end

    private def generate_gravatar_url(email : String, size : Int32 = 64) : String
      if email.size > 0 && size > 0
        gravatar = Digest::MD5.hexdigest(email.downcase)
        "https://www.gravatar.com/avatar/#{gravatar}.png?s=#{size}&d=identicon"
      else
        "https://www.gravatar.com/avatar?d=identicon&s=#{size}"
      end
    end
  end
end
