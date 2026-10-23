module JoobQUI
  # The second factors in PostgreSQL (`accounts.mfa_*` and `mfa_recovery_codes`). Every change that must happen once is a
  # single conditional statement, so two requests racing for it cannot both win; the swap of the recovery codes is one
  # transaction. Nothing here sees a plain secret: it is sealed before it arrives.
  class PgMfaStore < Api::Mfa::Store
    MAX_CODES = 50

    def state(account_id : Int64) : Api::Mfa::State?
      JOOBQ_DB.exec_query do |db|
        db.query_one?("SELECT mfa_enabled, mfa_secret, mfa_last_step FROM accounts WHERE id = $1", account_id) do |rs|
          Api::Mfa::State.new(rs.read(Bool), rs.read(String?), rs.read(Int64?))
        end
      end
    end

    def start_setup(account_id : Int64, sealed : String) : Bool
      exec("UPDATE accounts SET mfa_secret = $2 WHERE id = $1 AND NOT mfa_enabled", account_id, sealed) == 1
    end

    def enable(account_id : Int64, sealed : String, step : Int64, hashes : Array(String)) : Bool
      done = false
      JOOBQ_DB.transaction do |tx|
        connection = tx.connection
        next unless connection.exec("UPDATE accounts SET mfa_enabled = TRUE, mfa_last_step = $3 WHERE id = $1 AND NOT mfa_enabled AND mfa_secret = $2", account_id, sealed, step).rows_affected == 1

        write_codes(connection, account_id, hashes)
        done = true
      end
      done
    end

    def claim_step(account_id : Int64, step : Int64) : Bool
      exec("UPDATE accounts SET mfa_last_step = $2 WHERE id = $1 AND mfa_enabled AND (mfa_last_step IS NULL OR mfa_last_step < $2)", account_id, step) == 1
    end

    def recovery_hashes(account_id : Int64) : Array(String)
      hashes = [] of String
      JOOBQ_DB.exec_query do |db|
        db.query_each("SELECT code_hash FROM mfa_recovery_codes WHERE account_id = $1 AND used_at IS NULL ORDER BY id LIMIT $2", account_id, MAX_CODES.to_i64) { |rs| hashes << rs.read(String) }
      end
      hashes
    end

    def consume_recovery(account_id : Int64, hash : String) : Bool
      exec("UPDATE mfa_recovery_codes SET used_at = now() WHERE account_id = $1 AND code_hash = $2 AND used_at IS NULL", account_id, hash) == 1
    end

    def replace_recovery(account_id : Int64, hashes : Array(String)) : Bool
      done = false
      JOOBQ_DB.transaction do |tx|
        connection = tx.connection
        enabled = connection.query_one?("SELECT mfa_enabled FROM accounts WHERE id = $1 FOR UPDATE", account_id, &.read(Bool))
        next unless enabled

        write_codes(connection, account_id, hashes)
        done = true
      end
      done
    end

    def disable(account_id : Int64) : Bool
      found = false
      JOOBQ_DB.transaction do |tx|
        connection = tx.connection
        found = connection.exec("UPDATE accounts SET mfa_secret = NULL, mfa_enabled = FALSE, mfa_last_step = NULL WHERE id = $1", account_id).rows_affected == 1
        connection.exec("DELETE FROM mfa_recovery_codes WHERE account_id = $1", account_id) if found
      end
      found
    end

    private def write_codes(connection : DB::Connection, account_id : Int64, hashes : Array(String)) : Nil
      connection.exec("DELETE FROM mfa_recovery_codes WHERE account_id = $1", account_id)
      hashes.each { |hash| connection.exec("INSERT INTO mfa_recovery_codes (account_id, code_hash, created_at) VALUES ($1, $2, now())", account_id, hash) }
    end

    private def exec(sql : String, *args) : Int64
      JOOBQ_DB.exec_query { |db| db.exec(sql, *args).rows_affected }
    end
  end
end
