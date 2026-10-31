require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct LicensedDeployment
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :licensed_deployments
    include Persistence
    @[DB::Field(key: "id", converter: JoobQUI::ControlPlane::Records::UUIDStorage)]
    @_id_storage : String? = nil
    getter organization_id : UUID
    getter origin : String
    getter secret_hash : String
    getter disabled_at : Time?
    getter created_at : Time
  end
end
