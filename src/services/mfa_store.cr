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
      AccountRecord.update_by(
        {:id => account_id, :mfa_enabled => false} of Symbol => DB::Any,
        {:mfa_secret => sealed} of Symbol => DB::Any).rows_affected == 1
    end

    def enable(account_id : Int64, sealed : String, step : Int64, hashes : Array(String)) : Bool
      done = false
      JOOBQ_DB.transaction do
        changed = AccountRecord.update_by(
          {:id => account_id, :mfa_enabled => false, :mfa_secret => sealed} of Symbol => DB::Any,
          {:mfa_enabled => true, :mfa_last_step => step} of Symbol => DB::Any).rows_affected
        next unless changed == 1

        write_codes(account_id, hashes)
        done = true
      end
      done
    end

    def claim_step(account_id : Int64, step : Int64) : Bool
      AccountRecord.update_where(mfa_last_step: step) do |row|
        ((row.id == account_id) & (row.mfa_enabled == true)) & (row.mfa_last_step.null | (row.mfa_last_step < step))
      end == 1
    end

    def recovery_hashes(account_id : Int64) : Array(String)
      MfaRecoveryCodeRecord.where(account_id: account_id, used_at: nil).order(:id).limit(MAX_CODES).pluck(:code_hash, as: String)
    end

    def consume_recovery(account_id : Int64, hash : String) : Bool
      MfaRecoveryCodeRecord.update_by(
        {:account_id => account_id, :code_hash => hash, :used_at => nil} of Symbol => DB::Any,
        {:used_at => Time.utc} of Symbol => DB::Any).rows_affected == 1
    end

    def replace_recovery(account_id : Int64, hashes : Array(String)) : Bool
      done = false
      JOOBQ_DB.transaction do
        account = AccountRecord.where(id: account_id).with_query(&.lock).first
        next unless account && account.mfa_enabled

        write_codes(account_id, hashes)
        done = true
      end
      done
    end

    def disable(account_id : Int64) : Bool
      found = false
      JOOBQ_DB.transaction do
        found = AccountRecord.update_by(
          {:id => account_id} of Symbol => DB::Any,
          {:mfa_secret => nil, :mfa_enabled => false, :mfa_last_step => nil} of Symbol => DB::Any).rows_affected == 1
        MfaRecoveryCodeRecord.delete_by!(account_id: account_id) if found
      end
      found
    end

    private def write_codes(account_id : Int64, hashes : Array(String)) : Nil
      MfaRecoveryCodeRecord.delete_by!(account_id: account_id)
      MfaRecoveryCodeRecord.insert_all(hashes.map { |hash| {account_id: account_id, code_hash: hash} })
    end
  end
end
