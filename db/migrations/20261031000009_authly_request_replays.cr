module JoobQUI::Migrations
  # A table of the removed "Sign in with JoobQ" flow, kept so databases that applied this version stay in step.
  # Nothing maps it any more, so it is plain SQL; `DropAuthlyRequestReplays` removes the table.
  class AuthlyRequestReplays < CQL::Migration(20261031000009_i64)
    def up
      schema.exec("CREATE TABLE authly_request_replays (key_hash text PRIMARY KEY, expires_at timestamptz NOT NULL)")
      schema.exec("CREATE INDEX authly_request_replays_expiry ON authly_request_replays (expires_at)")
    end

    def down
      schema.exec("DROP TABLE IF EXISTS authly_request_replays")
    end
  end
end
