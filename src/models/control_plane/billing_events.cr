module JoobQUI::ControlPlane::Records
  struct BillingEvent
    include CQL::Model(String)
    db_context schema: SCHEMA, table: :billing_events, primary_key: :event_id

    getter created_at : Time
  end
end
