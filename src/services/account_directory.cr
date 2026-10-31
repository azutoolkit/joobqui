module JoobQUI
  # The accounts table as the admin pages manage it. Role and activity changes go through `AccountService#update`. The
  # last-admin check, the change and the revoking of the tokens the account made share one transaction under an advisory
  # lock, so two admins demoting each other at once cannot leave nobody. The sessions are ended once it has committed
  # (a Redis failure inside the transaction would undo a change that was right), retried once; if Redis still does not
  # answer the change stands, is logged, and is reported as "sessions not ended".
  class AccountDirectory < Api::Directory
    LOCK        = 7_426_121_002_i64
    RETRY_AFTER = 300.milliseconds
    GATE        = Sync::Mutex.new

    def list(offset : Int32, limit : Int32) : Array(Api::Member)
      members = [] of Api::Member
      JOOBQ_DB.exec_query do |db|
        db.query_each("SELECT id, email, username, role, active, created_at FROM accounts ORDER BY id LIMIT $1 OFFSET $2", limit.to_i64, offset.to_i64) do |rs|
          members << member(rs.read(Int64), rs.read(String), rs.read(String), rs.read(String), rs.read(Bool), rs.read(Time))
        end
      end
      members
    end

    def find(id : Int64) : Api::Member?
      AccountRecord.find(id).try { |account| member(account) }
    end

    # `locked`: an admin set it by hand, so single sign-on no longer changes the role from the provider's groups.
    def change_role(id : Int64, role : Api::Role, locked : Bool = false) : Api::Changed
      change(id, {:role => role.wire}, ends_sessions: true, lock_role: locked) do |account|
        {account.access.admin? && account.active && !role.admin?, role.value < account.access.value, account.role}
      end
    end

    # `validate: false` saves without checking the account's other fields (see `AccountService#delete`).
    def set_active(id : Int64, active : Bool, validate : Bool = true) : Api::Changed
      change(id, {:active => active.to_s}, ends_sessions: !active, validate: validate) { |account| {account.access.admin? && account.active && !active, !active && account.active, account.active ? "active" : "inactive"} }
    end

    # The block (run under the lock) says whether the change takes the account out of the active admins, whether it lowers
    # what the account may do (so the tokens it made go too), and what the account was, for the audit text.
    private def change(id : Int64, params : Hash(Symbol, String), ends_sessions : Bool, validate : Bool = true, lock_role : Bool = false, & : AccountRecord -> {Bool, Bool, String}) : Api::Changed
      revoked = 0
      previous = ""
      saved = nil
      # A change holds this transaction's connection and needs a second one for the save. One change at a time per
      # process keeps a small database pool from being used up by changes waiting on each other.
      GATE.synchronize { JOOBQ_DB.transaction do |tx|
        connection = tx.connection
        connection.exec("SELECT pg_advisory_xact_lock($1)", LOCK)
        account = AccountRecord.find(id) || raise Api::Directory::NotFound.new("No such account")
        leaves_admins, lowers, was = yield account
        previous = was
        if leaves_admins && connection.scalar("SELECT COUNT(*) FROM accounts WHERE role = 'admin' AND active AND id <> $1", id).as(Int64) == 0
          raise Api::Directory::LastAdmin.new
        end

        saved = AccountService.new.update(id, params, revoke_sessions: false, within_guard: true, validate: validate)
        connection.exec("UPDATE accounts SET role_locked = TRUE WHERE id = $1", id) if lock_role
        if lowers
          revoked = connection.exec("UPDATE tokens SET revoked_at = $2 WHERE created_by_account_id = $1 AND revoked_at IS NULL AND (expires_at IS NULL OR expires_at > $2)", id, Time.utc).rows_affected.to_i
        end
      end }
      AccountStanding.forget(id)
      MfaGate.forget(id)
      Api::Changed.new(member(saved.not_nil!), revoked, !ends_sessions || end_sessions(id), previous)
    rescue ex : AccountService::Error
      raise Api::Directory::Invalid.new(ex.message.to_s)
    end

    private def end_sessions(id : Int64) : Bool
      2.times do |attempt|
        SessionRevocations.revoke_all(id)
        return true
      rescue ex : ::Redis::Error
        JoobQUI.log.error { "Could not end the sessions of account #{id} (attempt #{attempt + 1} of 2): #{Api.clean(ex.message.to_s, 200)}" }
        sleep RETRY_AFTER if attempt == 0
      end
      false
    end

    private def member(account : AccountRecord) : Api::Member
      member(account.id.not_nil!, account.email, account.username, account.role, account.active, account.created_at)
    end

    private def member(id : Int64, email : String, username : String, role : String, active : Bool, created_at : Time) : Api::Member
      Api::Member.new(id, email, username, role, active, created_at.to_unix_ms)
    end
  end
end
