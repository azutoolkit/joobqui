require "./persistence"
require "../../db/control_plane_schema"

module JoobQUI::ControlPlane::Records
  struct BillingEvent
    include CQL::Model(String)
    db_context schema: SCHEMA, table: :billing_events, primary_key: :event_id

    include Persistence

    struct Columns
      def event_id
        id
      end
    end

    def event_id : String
      id!
    end

    getter created_at : Time
  end
end
