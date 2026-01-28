module JoobQUI
  class BetaService < BaseService
    MAX_BETA_USERS  = ENV.fetch("BETA_MAX_USERS", "10").to_i
    BETA_TRIAL_DAYS = 30

    class Error < Exception; end

    # Invite a user to the beta program
    def invite_beta_user(email : String, notes : String? = nil) : Hash(String, String | Bool)
      execute_operation("invite_beta_user") do
        return failure_response("Beta program is full") if beta_full?

        # Find or create account
        account = AccountRecord.query.where(email: email).first
        return failure_response("Account not found for #{email}") unless account

        account_id = account.id
        return failure_response("Invalid account") unless account_id

        # Check if already has subscription
        existing = SubscriptionRecord.find_by_account(account_id)
        if existing
          return failure_response("User already has a subscription") if existing.active?

          # Update existing to beta
          existing.is_beta = true
          existing.beta_notes = notes
          existing.plan = SubscriptionRecord::PLAN_TEAM
          existing.status = SubscriptionRecord::STATUS_TRIALING
          existing.trial_ends_at = Time.utc + BETA_TRIAL_DAYS.days
          existing.updated_at = Time.utc
          existing.save

          return success_response("Existing subscription upgraded to beta")
        end

        # Create beta subscription
        stripe_service = StripeService.new
        customer_id = stripe_service.create_customer(account)

        subscription = SubscriptionRecord.new(account_id, customer_id)
        subscription.is_beta = true
        subscription.beta_notes = notes
        subscription.plan = SubscriptionRecord::PLAN_TEAM
        subscription.status = SubscriptionRecord::STATUS_TRIALING
        subscription.trial_ends_at = Time.utc + BETA_TRIAL_DAYS.days
        subscription.save

        Log.info { "Beta user invited: #{email}" }
        success_response("Beta invitation created for #{email}")
      end
    end

    # Check if beta program is full
    def beta_full? : Bool
      beta_count >= MAX_BETA_USERS
    end

    # Get current beta user count
    def beta_count : Int64
      SubscriptionRecord.beta_count
    end

    # Get remaining beta slots
    def remaining_slots : Int32
      remaining = MAX_BETA_USERS - beta_count.to_i
      remaining > 0 ? remaining : 0
    end

    # Get all beta users
    def beta_users : Array(SubscriptionRecord)
      SubscriptionRecord.query.where(is_beta: true).all
    end

    # Revoke beta access
    def revoke_beta(account_id : Int64) : Hash(String, String | Bool)
      execute_operation("revoke_beta") do
        subscription = SubscriptionRecord.find_by_account(account_id)
        return failure_response("No subscription found") unless subscription
        return failure_response("Not a beta user") unless subscription.beta?

        subscription.is_beta = false
        subscription.plan = SubscriptionRecord::PLAN_FREE
        subscription.status = SubscriptionRecord::STATUS_ACTIVE
        subscription.trial_ends_at = nil
        subscription.updated_at = Time.utc
        subscription.save

        Log.info { "Beta access revoked for account #{account_id}" }
        success_response("Beta access revoked")
      end
    end

    # Convert beta user to paid subscription
    def convert_to_paid(account_id : Int64) : Hash(String, String | Bool)
      execute_operation("convert_to_paid") do
        subscription = SubscriptionRecord.find_by_account(account_id)
        return failure_response("No subscription found") unless subscription

        subscription.is_beta = false
        subscription.status = SubscriptionRecord::STATUS_ACTIVE
        subscription.trial_ends_at = nil
        subscription.updated_at = Time.utc
        subscription.save

        Log.info { "Beta user converted to paid: account #{account_id}" }
        success_response("Converted to paid subscription")
      end
    end
  end
end
