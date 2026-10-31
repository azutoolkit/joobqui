require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct OrganizationMembership
    include CQL::Model(Tuple(UUID, Int64))
    db_context schema: SCHEMA, table: :organization_memberships
    include Persistence

    # CQL has no composite-key persistence API. Use both columns in every mutation.
    @[DB::Field(ignore: true)]
    @id : Tuple(UUID, Int64)? = nil

    def id : Tuple(UUID, Int64)?
      key
    end

    def id? : Tuple(UUID, Int64)?
      key
    end

    def id! : Tuple(UUID, Int64)
      key
    end

    def key : Tuple(UUID, Int64)
      {organization_id, account_id}
    end

    getter organization_id : UUID
    getter account_id : Int64
    getter role : String
  end
end
