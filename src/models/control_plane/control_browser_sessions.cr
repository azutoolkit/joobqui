require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct ControlBrowserSession
    include CQL::Model(String)
    db_context schema: SCHEMA, table: :control_browser_sessions, primary_key: :token_hash
    include Persistence

    struct Columns
      def token_hash
        id
      end
    end

    def token_hash : String
      id!
    end

    getter source_token_hash : String
    getter account_id : Int64
    getter organization_id : UUID?
    getter environment_id : UUID?
    getter expires_at : Time
    getter revoked_at : Time?
  end
end
