require "../../src/db/identity_schema"

module JoobQUI::Migrations
  class AuthlyRequestReplays < CQL::Migration(20261031000009_i64)
    def up
      Identity.replay_table(schema)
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
