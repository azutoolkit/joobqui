module JoobQUI::Migrations
  # The replay ledger of the removed "Sign in with JoobQ" flow: nothing reads or writes it any more.
  class DropAuthlyRequestReplays < CQL::Migration(20261216000001_i64)
    def up
      schema.exec("DROP TABLE IF EXISTS authly_request_replays")
    end

    def down
      schema.exec("CREATE TABLE IF NOT EXISTS authly_request_replays (key_hash text PRIMARY KEY, expires_at timestamptz NOT NULL)")
      schema.exec("CREATE INDEX IF NOT EXISTS authly_request_replays_expiry ON authly_request_replays (expires_at)")
    end
  end
end
