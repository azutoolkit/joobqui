require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct LicensedAccessToken
    include CQL::Model(String)
    db_context schema: SCHEMA, table: :licensed_access_tokens, primary_key: :token_hash
    include Persistence

    struct Columns
      def token_hash
        id
      end
    end

    def token_hash : String
      id!
    end

    getter organization_id : UUID
    getter deployment_id : UUID
    getter account_id : Int64
    getter browser_hash : String
    getter expires_at : Time
    getter revoked_at : Time?
  end
end
