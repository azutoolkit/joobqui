module JoobQUI::ControlPlane::Records
  struct OrganizationMembership
    include CQL::Model({UUID, Int64})
    db_context schema: SCHEMA, table: :organization_memberships, primary_key: [:organization_id, :account_id]

    def key : Tuple(UUID, Int64)
      {organization_id, account_id}
    end

    getter organization_id : UUID
    getter account_id : Int64
    getter role : String
  end
end
