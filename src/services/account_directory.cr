module JoobQUI
  # The accounts table as the admin pages manage it. Role and activity changes go through `AccountService#update`. The
  # last-admin check, the change and the revoking of the tokens the account made share one transaction under an advisory
  # lock, so two admins demoting each other at once cannot leave nobody. The sessions are ended once it has committed
  # (a Redis failure inside the transaction would undo a change that was right), retried once; if Redis still does not
  # answer the change stands, is logged, and is reported as "sessions not ended".
  class AccountDirectory < Api::Directory
    LOCK = 7_426_121_002_i64
    GATE = Sync::Mutex.new

    def list(offset : Int32, limit : Int32) : Array(Api::Member)
      AccountRecord.order(:id).limit(limit).offset(offset).all.map { |account| member(account) }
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
      change(id, {:active => active.to_s}, ends_sessions: !active, validate: validate) do |account|
        AccountService.check_seat_available! if active && !account.active
        {account.access.admin? && account.active && !active, !active && account.active, account.active ? "active" : "inactive"}
      end
    end

    # Serializes local fiber CQL transactions before acquiring the cross-process PostgreSQL advisory lock.
    def self.with_admin_lock(& : DB::Connection ->) : Nil
      GATE.synchronize do
        JOOBQ_DB.transaction do |tx|
          connection = tx.connection
          connection.exec("SELECT pg_advisory_xact_lock($1)", LOCK)
          yield connection
        end
      end
    end

    # Raises `LastAdmin` if removing or demoting `account` would leave no active administrator.
    def self.ensure_not_last_admin!(id : Int64, leaves_admins : Bool) : Nil
      return unless leaves_admins

      if AccountRecord.where(role: "admin", active: true).where { |row| row.id != id }.count == 0
        raise Api::Directory::LastAdmin.new
      end
    end

    # The block (run under the lock) says whether the change takes the account out of the active admins, whether it lowers
    # what the account may do (so the tokens it made go too), and what the account was, for the audit text.
    private def change(id : Int64, params : Hash(Symbol, String), ends_sessions : Bool, validate : Bool = true, lock_role : Bool = false, & : AccountRecord -> {Bool, Bool, String}) : Api::Changed
      revoked = 0
      previous = ""
      saved = nil
      self.class.with_admin_lock do
        account = AccountRecord.find(id) || raise Api::Directory::NotFound.new("No such account")
        leaves_admins, lowers, was = yield account
        previous = was
        self.class.ensure_not_last_admin!(id, leaves_admins)

        saved = AccountService.new.update(id, params, revoke_sessions: false, within_guard: true, validate: validate)
        AccountRecord.update!(id, role_locked: true) if lock_role
        if lowers
          now = Time.utc
          revoked = TokenRecord.update_where(revoked_at: now) do |row|
            (row.created_by_account_id == id) & row.revoked_at.null & (row.expires_at.null | (row.expires_at > now))
          end.to_i
        end
      end
      AccountStanding.forget(id)
      MfaGate.forget(id)
      Api::Changed.new(member(saved.not_nil!), revoked, !ends_sessions || SecurityReset.end_sessions(id), previous)
    rescue ex : AccountService::Error
      raise Api::Directory::Invalid.new(ex.message.to_s)
    end

    private def member(account : AccountRecord) : Api::Member
      member(account.id.not_nil!, account.email, account.username, account.role, account.active, account.created_at)
    end

    private def member(id : Int64, email : String, username : String, role : String, active : Bool, created_at : Time) : Api::Member
      Api::Member.new(id, email, username, role, active, created_at.to_unix_ms)
    end
  end
end
