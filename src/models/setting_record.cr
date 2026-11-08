module JoobQUI
  # A setting saved in the console; `value` is sealed for a secret (see `Settings::Store`).
  struct SettingRecord
    include CQL::Model(String)
    db_context schema: JOOBQ_DB, table: :settings, primary_key: :name

    getter value : String
    getter updated_at : Time
    getter updated_by : String
  end
end
