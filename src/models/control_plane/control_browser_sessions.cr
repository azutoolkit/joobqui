module JoobQUI::ControlPlane::Records
  struct ControlBrowserSession
    include CQL::Model(String)
    db_context schema: SCHEMA, table: :control_browser_sessions, primary_key: :token_hash

    getter source_token_hash : String
    getter account_id : Int64
    getter organization_id : UUID?
    getter environment_id : UUID?
    getter expires_at : Time
    getter revoked_at : Time?
  end
end
