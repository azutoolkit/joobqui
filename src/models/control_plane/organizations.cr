require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct Organization
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :organizations
    include Persistence
    @[DB::Field(key: "id", converter: JoobQUI::ControlPlane::Records::UUIDStorage)]
    @_id_storage : String? = nil
    getter slug : String
    getter name : String
    getter created_at : Time
    getter settings_revision : Int64
  end
end
