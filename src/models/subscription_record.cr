require "cql"

module JoobQUI
  struct SubscriptionRecord
    include CQL::Model(Int64)
    db_context schema: JOOBQ_DB, table: :subscriptions

    # Plan types
    PLAN_FREE       = "free"
    PLAN_TEAM       = "team"
    PLAN_ENTERPRISE = "enterprise"

    # Status types
    STATUS_ACTIVE   = "active"
    STATUS_TRIALING = "trialing"
    STATUS_PAST_DUE = "past_due"
    STATUS_CANCELED = "canceled"
    STATUS_UNPAID   = "unpaid"

    property id : Int64?
    property account_id : Int64
    property stripe_customer_id : String
    property stripe_subscription_id : String?
    property stripe_price_id : String?
    property plan : String = "free"
    property status : String = "active"
    property current_period_start : Time?
    property current_period_end : Time?
    property trial_ends_at : Time?
    property is_beta : Bool = false
    property beta_notes : String?
    property created_at : Time = Time.utc
    property updated_at : Time = Time.utc

    def initialize(@account_id : Int64, @stripe_customer_id : String)
    end

    def active? : Bool
      status == STATUS_ACTIVE || status == STATUS_TRIALING
    end

    def trialing? : Bool
      status == STATUS_TRIALING
    end

    def past_due? : Bool
      status == STATUS_PAST_DUE
    end

    def canceled? : Bool
      status == STATUS_CANCELED
    end

    def pro? : Bool
      active? && (plan == PLAN_TEAM || plan == PLAN_ENTERPRISE)
    end

    def free? : Bool
      plan == PLAN_FREE
    end

    def beta? : Bool
      is_beta
    end

    def trial_days_remaining : Int32?
      return nil unless trial_ends_at
      days = ((trial_ends_at.not_nil! - Time.utc).total_days).to_i
      days > 0 ? days : 0
    end

    def period_days_remaining : Int32?
      return nil unless current_period_end
      days = ((current_period_end.not_nil! - Time.utc).total_days).to_i
      days > 0 ? days : 0
    end

    def self.find_by_account(account_id : Int64) : SubscriptionRecord?
      query.where(account_id: account_id).first
    end

    def self.find_by_stripe_customer(customer_id : String) : SubscriptionRecord?
      query.where(stripe_customer_id: customer_id).first
    end

    def self.find_by_stripe_subscription(subscription_id : String) : SubscriptionRecord?
      query.where(stripe_subscription_id: subscription_id).first
    end

    def self.beta_count : Int64
      query.where(is_beta: true).count
    end

    def self.active_subscriptions : Array(SubscriptionRecord)
      query.where(status: STATUS_ACTIVE).all
    end
  end
end
