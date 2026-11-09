module JoobQUI
  # A join token of a `--worker` process (`Api::WorkerJoin`). Only the token's hash is stored.
  struct WorkerJoinTokenRecord
    include CQL::Model(Int64)
    include AtomicWrites
    db_context schema: JOOBQ_DB, table: :worker_join_tokens

    getter name : String
    getter token_hash : String
    getter hint : String
    getter created_by : String
    getter created_at : Time
    getter expires_at : Time?
    getter last_used_at : Time?
    getter last_used_from : String?
    getter revoked_at : Time?

    def to_api : Api::WorkerJoin::Token
      Api::WorkerJoin::Token.of(id!, name, hint, created_by, created_at, expires_at, last_used_at, last_used_from, revoked_at)
    end
  end
end
