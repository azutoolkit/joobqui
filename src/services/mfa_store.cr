module JoobQUI
  # Conditional writes claim each step or recovery code once. CQL queries inside
  # a schema transaction share its connection, including the account row lock.
  class PgMfaStore < Api::Mfa::Store
    MAX_CODES = 50

    def state(account_id : Int64) : Api::Mfa::State?
      AccountRecord.find(account_id).try do |account|
        Api::Mfa::State.new(account.mfa_enabled, account.mfa_secret, account.mfa_last_step)
      end
    end

    def start_setup(account_id : Int64, sealed : String) : Bool
      JOOBQ_DB.update.table(:accounts).set(mfa_secret: sealed)
        .where(id: account_id, mfa_enabled: false).commit.rows_affected == 1
    end

    def enable(account_id : Int64, sealed : String, step : Int64, hashes : Array(String)) : Bool
      done = false
      JOOBQ_DB.transaction do
        changed = JOOBQ_DB.update.table(:accounts).set(mfa_enabled: true, mfa_last_step: step)
          .where(id: account_id, mfa_enabled: false, mfa_secret: sealed).commit.rows_affected
        next unless changed == 1

        write_codes(account_id, hashes)
        done = true
      end
      done
    end

    def claim_step(account_id : Int64, step : Int64) : Bool
      JOOBQ_DB.update.table(:accounts).set(mfa_last_step: step).where(id: account_id, mfa_enabled: true)
        .where { accounts.mfa_last_step.is_null | (accounts.mfa_last_step < step) }.commit.rows_affected == 1
    end

    def recovery_hashes(account_id : Int64) : Array(String)
      MfaRecoveryCodeRecord.where(account_id: account_id, used_at: nil).order(:id).limit(MAX_CODES).pluck(:code_hash, as: String)
    end

    def consume_recovery(account_id : Int64, hash : String) : Bool
      JOOBQ_DB.update.table(:mfa_recovery_codes).set(used_at: Time.utc)
        .where(account_id: account_id, code_hash: hash, used_at: nil).commit.rows_affected == 1
    end

    def replace_recovery(account_id : Int64, hashes : Array(String)) : Bool
      done = false
      JOOBQ_DB.transaction do
        account = JOOBQ_DB.query.from(:accounts).where(id: account_id).lock.first(AccountRecord)
        next unless account && account.mfa_enabled

        write_codes(account_id, hashes)
        done = true
      end
      done
    end

    def disable(account_id : Int64) : Bool
      found = false
      JOOBQ_DB.transaction do
        found = JOOBQ_DB.update.table(:accounts).set(mfa_secret: nil, mfa_enabled: false, mfa_last_step: nil)
          .where(id: account_id).commit.rows_affected == 1
        JOOBQ_DB.delete.from(:mfa_recovery_codes).where(account_id: account_id).commit if found
      end
      found
    end

    private def write_codes(account_id : Int64, hashes : Array(String)) : Nil
      JOOBQ_DB.delete.from(:mfa_recovery_codes).where(account_id: account_id).commit
      hashes.each do |hash|
        JOOBQ_DB.insert.into(:mfa_recovery_codes).values(account_id: account_id, code_hash: hash, created_at: Time.utc).commit
      end
    end
  end
end
