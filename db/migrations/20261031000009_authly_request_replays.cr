module JoobQUI::Migrations
  # A table no code reads or writes any more. It was created in every database by this migration, so the migration
  # and the mapping in `src/db/schema.cr` stay: nothing is dropped from a database.
  class AuthlyRequestReplays < CQL::Migration(20261031000009_i64)
    def up
      schema.table :authly_request_replays do
        primary :key_hash, String, auto_increment: false, sql_type: :text
        timestamp :expires_at, sql_type: :timestamptz
        index [:expires_at], name: "authly_request_replays_expiry"
      end
      schema.authly_request_replays.create!
      schema.alter :authly_request_replays do
        change_column :key_hash, String, sql_type: :text
        change_column :expires_at, Time, sql_type: :timestamptz
      end
    end

    def down
      schema.authly_request_replays.drop!
    end
  end
end
