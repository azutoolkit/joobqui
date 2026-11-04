module JoobQUI::ControlPlane::Records
  struct BillingAccount
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :billing_accounts, primary_key: :organization_id

    getter customer_id : String
    getter subscription_id : String?
    getter state : String
    getter paid_until : Time?
    getter verified_at : Time?
    getter financial_hold : Bool
    getter tier : String
    getter max_users : Int32
    getter max_deployments : Int32
    getter sso_allowed : Bool
    getter manual_override : Bool

    def manual_override? : Bool
      @manual_override
    end

    def sso_allowed? : Bool
      @sso_allowed
    end

    def financial_hold? : Bool
      @financial_hold
    end
  end
end
