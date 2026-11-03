require "../persistence/atomic_writes"

module JoobQUI
  struct AuthlyRequestReplayRecord
    include CQL::Model(String)
    include AtomicWrites
    db_context schema: JOOBQ_DB, table: :authly_request_replays, primary_key: :key_hash

    getter expires_at : Time
  end
end
