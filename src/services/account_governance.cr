module JoobQUI
  # Erasing an account and exporting what is held about it (`Api::Governance`).
  #
  # Erasing keeps the `accounts` row, because audit rows and tokens refer to it by id, but nothing about the person: the
  # email and username become `erased-<id>@invalid`, the password hash a hash of a password nobody knows, and the account
  # is inactive. In the same transaction (and under the advisory lock of `AccountDirectory`, so it cannot race a role
  # change into leaving no admin) the audit rows that name the account are rewritten, and its tokens are revoked and
  # lose the name of their maker. Ending the sessions comes after the commit, as in `AccountDirectory`.
  #
  # Audit rows are matched on the exact email or username (any case), as actor, as `attempt:<name>` (a failed sign-in)
  # and as target. A username is short and may equal something else (a queue called `ops`), so as a target it counts
  # only on rows about accounts and sign-ins (`user.*`, `account.*`, `session.*`); the email is rewritten wherever it is
  # the whole of the actor or target. An address inside the free-text detail of a row is not found.
  class AccountGovernance < Api::Governance
    # The most audit events an export lists; `audit_events_truncated` says when there were more.
    EXPORT_LIMIT = 5000

    def self.tombstone(id : Int64) : String
      "erased-#{id}@invalid"
    end

    def erase(id : Int64) : Api::Erased
      tombstone = self.class.tombstone(id)
      revoked = 0
      rewritten = 0
      JOOBQ_DB.transaction do |tx|
        connection = tx.connection
        connection.exec("SELECT pg_advisory_xact_lock($1)", AccountDirectory::LOCK)
        found = connection.query_one?("SELECT email, username, role, active FROM accounts WHERE id = $1 FOR UPDATE", id) { |rs| {rs.read(String), rs.read(String), rs.read(String), rs.read(Bool)} }
        raise Api::Directory::NotFound.new("No such account") unless found

        email, username, role, active = found
        raise Api::Governance::AlreadyErased.new if email == tombstone
        if role == "admin" && active && connection.scalar("SELECT COUNT(*) FROM accounts WHERE role = 'admin' AND active AND id <> $1", id).as(Int64) == 0
          raise Api::Directory::LastAdmin.new
        end

        rewritten = rewrite_audit(connection, tombstone, email.downcase, username.downcase)
        revoked = connection.exec("UPDATE tokens SET revoked_at = $2 WHERE created_by_account_id = $1 AND revoked_at IS NULL", id, Time.utc).rows_affected.to_i
        connection.exec("UPDATE tokens SET created_by = $2 WHERE created_by_account_id = $1 OR lower(created_by) = $3 OR lower(created_by) = $4", id, tombstone, email.downcase, username.downcase)
        # Nothing that identifies the person at the provider, and no second factor, outlives the erasure; the address counts as
        # confirmed so that an old confirmation link cannot switch an erased signup on again.
        connection.exec("UPDATE accounts SET email = $2, username = $2, active = false, email_verified = TRUE, password_hash = $3, updated_at = $4, " \
                        "oidc_issuer = NULL, oidc_subject = NULL, mfa_secret = NULL, mfa_enabled = FALSE, mfa_last_step = NULL WHERE id = $1",
          id, tombstone, ::Crypto::Bcrypt::Password.create(Random::Secure.hex(32)).to_s, Time.utc)
        connection.exec("DELETE FROM mfa_recovery_codes WHERE account_id = $1", id)
      end
      AccountStanding.forget(id)
      Api::Erased.new(id, tombstone, revoked, rewritten, end_sessions(id))
    end

    def export(id : Int64) : Api::AccountExport?
      account = JOOBQ_DB.exec_query do |db|
        db.query_one?("SELECT id, email, username, role, active, created_at, updated_at, oidc_issuer, oidc_subject, mfa_enabled FROM accounts WHERE id = $1", id) do |rs|
          Api::ExportedAccount.new(rs.read(Int64), rs.read(String), rs.read(String), rs.read(String), rs.read(Bool), rs.read(Time).to_unix_ms, rs.read(Time).to_unix_ms,
            rs.read(String?), rs.read(String?), rs.read(Bool))
        end
      end
      return unless account

      names = [account.email.downcase, account.username.downcase, self.class.tombstone(id)].uniq!
      marks = names.map_with_index { |_, i| "$#{i + 2}" }.join(", ")
      args = [(EXPORT_LIMIT + 1).to_i64] of DB::Any
      names.each { |name| args << name }
      events = [] of Api::AuditEvent
      JOOBQ_DB.exec_query do |db|
        db.query_each("SELECT id, occurred_at, actor, role, client, action, target, detail, outcome, request_id FROM audit_events " \
                      "WHERE lower(actor) IN (#{marks}) OR lower(target) IN (#{marks}) ORDER BY id DESC LIMIT $1", args: args) do |rs|
          events << Api::AuditEvent.new(rs.read(Int64), rs.read(Time).to_unix_ms, rs.read(String), rs.read(String), rs.read(String),
            rs.read(String), rs.read(String), rs.read(String?), rs.read(String), rs.read(String))
        end
      end
      Api::AccountExport.new(account, events.first(EXPORT_LIMIT), events.size > EXPORT_LIMIT, Time.utc.to_unix_ms)
    end

    # The rows where the account's email or username is the actor, or the email is the target (or the username, on rows
    # about accounts and sign-ins); how many rows changed.
    private def rewrite_audit(connection : DB::Connection, tombstone : String, email : String, username : String) : Int32
      actors = connection.exec("UPDATE audit_events SET actor = $1 WHERE lower(actor) IN ($2, $3, $4, $5, $6)", tombstone, email, username, "attempt:#{email}", "attempt:#{username}", "sso:#{email}").rows_affected
      targets = connection.exec("UPDATE audit_events SET target = $1 WHERE lower(target) = $2 OR (lower(target) = $3 AND (action LIKE 'user.%' OR action LIKE 'account.%' OR action LIKE 'session.%'))",
        tombstone, email, username).rows_affected
      (actors + targets).to_i
    end

    private def end_sessions(id : Int64) : Bool
      2.times do |attempt|
        SessionRevocations.revoke_all(id)
        return true
      rescue ex : ::Redis::Error
        JoobQUI.log.error { "Could not end the sessions of account #{id} (attempt #{attempt + 1} of 2): #{Api.clean(ex.message.to_s, 200)}" }
        sleep AccountDirectory::RETRY_AFTER if attempt == 0
      end
      false
    end
  end
end
