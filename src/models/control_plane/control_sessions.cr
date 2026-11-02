module JoobQUI::ControlPlane::Records
  struct ControlSession
    include CQL::Model(String)
    db_context schema: SCHEMA, table: :control_sessions, primary_key: :token_hash

    getter account_id : Int64
    getter expires_at : Time
    getter revoked_at : Time?
  end
end
