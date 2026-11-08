require "./store"

module JoobQUI::Settings
  # The `settings` table.
  class PgStore < Store
    def rows : Array(Row)
      SettingRecord.all.map { |record| Row.new(record.id!, record.value, record.updated_at, record.updated_by) }
    end

    def put_all(rows : Array({String, String?}), by : String) : Nil
      JOOBQ_DB.transaction { rows.each { |name, value| put(name, value, by) } }
    end

    def put(name : String, value : String?, by : String) : Nil
      if value
        JOOBQ_DB.insert.into(:settings).values(name: name, value: value, updated_at: Time.utc, updated_by: by[0, Math.min(by.size, 255)])
          .on_conflict(:name).do_update(:value, :updated_at, :updated_by).commit
      else
        SettingRecord.delete_by!(name: name)
      end
    end
  end
end
