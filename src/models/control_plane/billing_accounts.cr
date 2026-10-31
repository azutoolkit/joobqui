require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct BillingAccount
    include CQL::Model(UUID)
    db_context schema: SCHEMA, table: :billing_accounts, primary_key: :organization_id
    include Persistence

    struct Columns
      def organization_id
        id
      end
    end

    @[DB::Field(key: "organization_id", converter: JoobQUI::ControlPlane::Records::UUIDStorage)]
    @_id_storage : String? = nil

    def organization_id : UUID
      id!
    end

    getter customer_id : String
    getter subscription_id : String?
    getter state : String
    getter paid_until : Time?
    getter verified_at : Time?
    getter financial_hold : Bool
  end
end
