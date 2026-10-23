module JoobQUI
  # The accounts table as the admin pages manage it. Role and activity changes go through `AccountService#update`, which
  # ends the account's sessions; the last-admin check and the change share one transaction under an advisory lock, so two
  # admins demoting each other at once cannot leave nobody.
  class AccountDirectory < Api::Directory
    LOCK = 7_426_121_002_i64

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

    def change_role(id : Int64, role : Api::Role) : Api::Member
      change(id, {:role => role.wire}) { |account| account.access.admin? && account.active && !role.admin? }
    end

    def set_active(id : Int64, active : Bool) : Api::Member
      change(id, {:active => active.to_s}) { |account| account.access.admin? && account.active && !active }
    end

    # `removes_admin` says whether the change takes the account out of the active admins.
    private def change(id : Int64, params : Hash(Symbol, String), & : AccountRecord -> Bool) : Api::Member
      result = nil
      JOOBQ_DB.transaction do |tx|
        tx.connection.exec("SELECT pg_advisory_xact_lock($1)", LOCK)
        account = AccountRecord.find!(id)
        if yield(account)
          others = tx.connection.scalar("SELECT COUNT(*) FROM accounts WHERE role = 'admin' AND active AND id <> $1", id).as(Int64)
          raise Api::Directory::LastAdmin.new if others == 0
        end
        result = member(AccountService.new.update(id, params))
      end
      result.not_nil!
    end

    private def member(account : AccountRecord) : Api::Member
      member(account.id.not_nil!, account.email, account.username, account.role, account.active, account.created_at)
    end

    private def member(id : Int64, email : String, username : String, role : String, active : Bool, created_at : Time) : Api::Member
      Api::Member.new(id, email, username, role, active, created_at.to_unix_ms)
    end
  end
end
