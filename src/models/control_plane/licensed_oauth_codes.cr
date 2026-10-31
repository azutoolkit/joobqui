require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct LicensedOauthCode
    include CQL::Model(String)
    db_context schema: SCHEMA, table: :licensed_oauth_codes, primary_key: :code_hash
    include Persistence

    struct Columns
      def code_hash
        id
      end
    end

    def code_hash : String
      id!
    end

    getter organization_id : UUID
    getter deployment_id : UUID
    getter account_id : Int64
    getter browser_hash : String
    getter challenge : String
    getter expires_at : Time
  end
end
