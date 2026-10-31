require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct Environment
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :environments
    include Persistence
    @[DB::Field(key: "id", converter: JoobQUI::ControlPlane::Records::UUIDStorage)]
    @_id_storage : String? = nil
    getter organization_id : UUID
    getter slug : String
    getter name : String
    getter sealed_credentials : String
    getter credential_revision : Int64
    getter status : String
    getter probe_summary : JSON::Any
    getter created_at : Time
    getter updated_at : Time
    getter settings_revision : Int64
  end
end
