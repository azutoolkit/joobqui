require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct ControlToken
    include CQL::Model(String)
    db_context schema: SCHEMA, table: :control_tokens, primary_key: :token_hash
    include Persistence

    struct Columns
      def token_hash
        id
      end
    end

    def token_hash : String
      id!
    end

    # The management API's public UUID is separate from the token-hash primary key.
    @[DB::Field(key: "id")]
    @management_uuid : UUID

    def management_id : UUID
      @management_uuid
    end

    getter organization_id : UUID
    getter account_id : Int64
    getter environment_id : UUID?
    getter expires_at : Time?
    getter revoked_at : Time?
    getter created_at : Time
  end
end
