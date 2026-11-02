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
  end
end
