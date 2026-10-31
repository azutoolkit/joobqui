require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct IdempotencyKey
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :idempotency_keys
    include Persistence
    @[DB::Field(key: "id", converter: JoobQUI::ControlPlane::Records::UUIDStorage)]
    @_id_storage : String? = nil
    getter organization_id : UUID
    getter environment_id : UUID
    getter operation : String
    getter key : String
    getter fingerprint : String
    getter lease_token : UUID
    getter state : String
    getter lease_until : Time
    getter expires_at : Time
    getter response_status : Int32?
    getter response_body : String?
    getter created_at : Time
  end
end
