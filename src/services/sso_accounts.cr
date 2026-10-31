module JoobQUI
  # The accounts table as single sign-on reads and writes it (`accounts.oidc_issuer` and `oidc_subject`, unique together).
  class SsoAccounts < Api::Sso::Accounts
    def by_subject(issuer : String, subject : String) : Api::Sso::Person?
      AccountRecord.find_by(oidc_issuer: issuer, oidc_subject: subject).try { |account| person(account) }
    end

    def by_email(email : String) : Api::Sso::Person?
      AccountRecord.find_by(email: email.strip.downcase).try { |account| person(account) }
    end

    # One conditional statement: the account is tied only if it has no subject, so a second sign-in racing this one, or an
    # account that already belongs to someone, is not overwritten. A subject that another account has is refused by the
    # unique index.
    def link(id : Int64, issuer : String, subject : String) : Bool
      AccountRecord.update_by(
        {:id => id, :oidc_subject => nil} of Symbol => DB::Any,
        {:oidc_issuer => issuer, :oidc_subject => subject} of Symbol => DB::Any).rows_affected == 1
    rescue ex
      return false if AccountService.unique_violation?(ex)

      raise ex
    end

    # `link` plus the pre-hijack defence, in one transaction (see `Api::Sso::Accounts#link_existing`). The sessions end after the
    # commit, through the common security reset, which also revokes the tokens the account made.
    def link_existing(id : Int64, issuer : String, subject : String) : Bool
      linked = false
      JOOBQ_DB.transaction do
        linked = AccountRecord.update_by(
          {:id => id, :oidc_subject => nil} of Symbol => DB::Any,
          {:oidc_issuer => issuer, :oidc_subject => subject,
           :password_hash => ::Crypto::Bcrypt::Password.create(Random::Secure.hex(32)).to_s,
           :mfa_secret => nil, :mfa_enabled => false, :mfa_last_step => nil, :updated_at => Time.utc} of Symbol => DB::Any).rows_affected == 1
        MfaRecoveryCodeRecord.delete_by!(account_id: id) if linked
      end
      return false unless linked

      JoobQUI.log.warn { "Account #{id} could not have all its sessions and tokens ended when it was linked to single sign-on" } unless SecurityReset.run(id).complete
      true
    rescue ex
      return false if AccountService.unique_violation?(ex)

      raise ex
    end

    def create(email : String, username : String, role : Api::Role, issuer : String, subject : String) : Api::Sso::Person
      # A password nobody knows (it is never shown or kept), strong enough for the rules; signing in is by the provider.
      account = begin
        AccountService.new.create(email, username, "Aa1!#{Random::Secure.hex(24)}", role)
      rescue ex : AccountService::Error
        raise Api::Sso::Accounts::EmailTaken.new if ex.message == "Email is already registered"

        raise ex
      end
      id = account.id.not_nil!
      # The account and its link are one thing: if the subject cannot be tied to it (another account has it, or the database
      # fails), the account is removed again, so a sign-in never leaves a row nobody can use.
      linked = begin
        link(id, issuer, subject)
      rescue ex
        discard(id)
        raise ex
      end
      unless linked
        discard(id)
        raise Api::Sso::Accounts::EmailTaken.new
      end

      Api::Sso::Person.new(id, account.email, account.username, account.access, account.active, subject, issuer)
    end

    private def discard(id : Int64) : Nil
      AccountRecord.delete_by!(id: id, oidc_subject: nil)
    end

    # As an admin's change: the last-admin check, the tokens the account made, and its sessions (which end).
    def change_role(id : Int64, role : Api::Role) : Nil
      changed = AccountDirectory.new.change_role(id, role, locked: false)
      JoobQUI.log.warn { "The role of account #{id} changed through single sign-on, but its sessions could not be ended" } unless changed.sessions_ended
    end

    private def person(account : AccountRecord) : Api::Sso::Person
      Api::Sso::Person.new(account.id!, account.email, account.username, account.access, account.active,
        account.oidc_subject, account.oidc_issuer, account.role_locked, account.email_verified)
    end
  end
end
