module JoobQUI::Migrations
  # Join tokens for `--worker` processes started elsewhere (Settings → Workers): only the token's SHA-256 is kept, with
  # its first characters (`hint`) to recognise it, who made it, when it was last used and from where, and when it stops.
  class CreateWorkerJoinTokens < CQL::Migration(20261109100001_i64)
    def up
      schema.table :worker_join_tokens do
        primary :id, Int64
        varchar :name, size: 100
        varchar :token_hash, size: 64, unique: true
        varchar :hint, size: 16
        varchar :created_by, size: 255
        column :created_at, Time, sql_type: :timestamptz
        column :expires_at, Time, null: true, sql_type: :timestamptz
        column :last_used_at, Time, null: true, sql_type: :timestamptz
        varchar :last_used_from, size: 64, null: true
        column :revoked_at, Time, null: true, sql_type: :timestamptz
      end
      schema.worker_join_tokens.create!
    end

    def down
      schema.worker_join_tokens.drop!
    end
  end
end
