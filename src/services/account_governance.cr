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
        account = JOOBQ_DB.query.from(:accounts).where(id: id).lock.first(AccountRecord)
        raise Api::Directory::NotFound.new("No such account") unless account

        email, username = account.email.downcase, account.username.downcase
        raise Api::Governance::AlreadyErased.new if account.email == tombstone
        if account.access.admin? && account.active && AccountRecord.where(role: "admin", active: true).where { |row| row.id != id }.count == 0
          raise Api::Directory::LastAdmin.new
        end

        rewritten = rewrite_audit(tombstone, email, username)
        revoked = JOOBQ_DB.update.table(:tokens).set(revoked_at: Time.utc)
          .where(created_by_account_id: id, revoked_at: nil).commit.rows_affected.to_i
        JOOBQ_DB.update.table(:tokens).set(created_by: tombstone)
          .where("created_by_account_id = ? OR lower(created_by) = ? OR lower(created_by) = ?", id, email, username).commit
        # Provider identity and second factors must not outlive erasure. Mark the
        # address confirmed so an old verification link cannot reactivate it.
        JOOBQ_DB.update.table(:accounts).set(email: tombstone, username: tombstone, active: false, email_verified: true,
          password_hash: ::Crypto::Bcrypt::Password.create(Random::Secure.hex(32)).to_s, updated_at: Time.utc,
          oidc_issuer: nil, oidc_subject: nil, mfa_secret: nil, mfa_enabled: false, mfa_last_step: nil).where(id: id).commit
        JOOBQ_DB.delete.from(:mfa_recovery_codes).where(account_id: id).commit
      end
      AccountStanding.forget(id)
      Api::Erased.new(id, tombstone, revoked, rewritten, end_sessions(id))
    end

    def export(id : Int64) : Api::AccountExport?
      record = AccountRecord.find(id) || return
      account = Api::ExportedAccount.new(record.id!, record.email, record.username, record.role, record.active,
        record.created_at.to_unix_ms, record.updated_at.to_unix_ms, record.oidc_issuer, record.oidc_subject, record.mfa_enabled)
      email, username, tombstone = account.email.downcase, account.username.downcase, self.class.tombstone(id)
      events = AuditEventRecord.where(
        "lower(actor) IN (?, ?, ?) OR lower(target) IN (?, ?, ?)", email, username, tombstone, email, username, tombstone)
        .order(id: :desc).limit(EXPORT_LIMIT + 1).all.map(&.to_api)
      Api::AccountExport.new(account, events.first(EXPORT_LIMIT), events.size > EXPORT_LIMIT, Time.utc.to_unix_ms)
    end

    # Match complete identities only; usernames count as targets only for account/sign-in events.
    private def rewrite_audit(tombstone : String, email : String, username : String) : Int32
      actors = JOOBQ_DB.update.table(:audit_events).set(actor: tombstone)
        .where("lower(actor) IN (?, ?, ?, ?, ?)", email, username, "attempt:#{email}", "attempt:#{username}", "sso:#{email}").commit.rows_affected
      targets = JOOBQ_DB.update.table(:audit_events).set(target: tombstone)
        .where("lower(target) = ? OR (lower(target) = ? AND (action LIKE 'user.%' OR action LIKE 'account.%' OR action LIKE 'session.%'))", email, username).commit.rows_affected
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
