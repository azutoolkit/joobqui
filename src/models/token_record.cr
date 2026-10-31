require "./persistence/atomic_writes"

module JoobQUI
  struct TokenRecord
    include CQL::ActiveRecord::Model(Int64)
    include AtomicWrites
    db_context schema: JOOBQ_DB, table: :tokens

    getter name : String
    getter token_hash : String
    getter role : String
    getter created_by : String
    getter created_by_account_id : Int64?
    getter created_at : Time
    getter expires_at : Time?
    getter last_used_at : Time?
    getter revoked_at : Time?

    belongs_to :account, AccountRecord, :created_by_account_id

    def to_api : Api::ApiToken
      expires_ms = expires_at.try(&.to_unix_ms)
      revoked_ms = revoked_at.try(&.to_unix_ms)
      Api::ApiToken.new(id!, name, role, created_by, created_at.to_unix_ms, expires_ms,
        last_used_at.try(&.to_unix_ms), revoked_ms, Api::ApiToken.status_of(expires_ms, revoked_ms))
    end
  end
end
