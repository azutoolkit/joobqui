module JoobQUI
  struct MfaRecoveryCodeRecord
    include CQL::ActiveRecord::Model(Int64)
    db_context schema: JOOBQ_DB, table: :mfa_recovery_codes

    getter account_id : Int64
    getter code_hash : String
    getter used_at : Time?
    getter created_at : Time

    belongs_to :account, AccountRecord, :account_id, optional: false
  end
end
