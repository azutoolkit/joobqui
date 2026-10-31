module JoobQUI
  struct NotificationChannelRecord
    include CQL::ActiveRecord::Model(Int64)
    db_context schema: JOOBQ_DB, table: :notification_channels

    getter name : String
    getter kind : String
    getter enabled : Bool
    getter min_severity : String
    getter email : String?
    getter url_sealed : String?
    getter secret_sealed : String?
    getter created_at : Time
    getter updated_at : Time
  end
end
