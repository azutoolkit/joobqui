# src/services/account_service.cr

module JoobQUI
  class AccountService
    class Error < Exception; end

    LAST_ADMIN = "This is the last active administrator: make another account an administrator first."

    # Enforces the active user seat limit from the current license tier (`max_users == 0` means unlimited).
    def self.check_seat_available!(active_count : Int32? = nil, max_users : Int32? = nil) : Nil
      limit = max_users || Licensing::DeploymentVerifier.current.try(&.max_users) || 0
      return if limit <= 0
      count = active_count || (JoobQUI.database_configured? ? AccountRecord.where(active: true).count.to_i : 0)
      if count >= limit
        raise Error.new("license_user_limit_reached: Your license allows up to #{limit} active users.")
      end
    end

    # Emails are stored as people sign in with them: trimmed and lower-cased (`SessionsService` looks them up that way).
    # An account that is not `verified` starts inactive, until its email address is confirmed (`AccountRecovery`).
    # An unverified account whose confirmation link has expired is replaced by a fresh sign-up with its email: nobody
    # else can ever use that address otherwise. A verified account, or one an administrator switched off, never is.
    def create(email : String, username : String, password : String, role : Api::Role = Api::Role::Viewer, verified : Bool = true) : AccountRecord
      # Validate password strength before creating account
      password_errors = AccountRecord.validate_password(password)
      raise Error.new(password_errors.join(", ")) unless password_errors.empty?

      email = email.strip.downcase
      drop_stale_unverified(email)
      raise Error.new("Email is already registered") if AccountRecord.find_by(email: email)
      self.class.check_seat_available! if verified

      account = AccountRecord.new(email: email, username: username.strip, password: password, role: role)
      account.email_verified = verified
      account.active = verified
      errors = account.validate
      raise Error.new(errors.join(", ")) unless errors.empty?

      account.save || raise Error.new("The account could not be saved")
      AccountRecord.find_by!(email: email) # saving does not hand back the id, so there is nothing to reload
    rescue ex
      # Two sign-ups for one email can both pass the check above; the loser meets the unique index.
      raise Error.new("Email is already registered") if self.class.unique_violation?(ex)

      raise ex
    end

    def self.unique_violation?(error : Exception) : Bool
      text = error.message.to_s.downcase
      text.includes?("duplicate key") || text.includes?("unique constraint")
    end

    # Changing an account. A change of role or activity is never made here: it goes through `AccountDirectory`, the one
    # place that keeps the last active administrator from being demoted or switched off (`within_guard` is how the
    # directory calls back in to save). `revoke_sessions: false` leaves ending the sessions to the caller. `validate:
    # false` saves without checking the account's other fields, for a switch-off of an old row that no longer passes them.
    def update(id : Int64, params : Hash(Symbol, String), revoke_sessions : Bool = true, within_guard : Bool = false, validate : Bool = true) : AccountRecord
      unless within_guard
        directory = AccountDirectory.new
        guarded do
          if name = params[:role]?
            directory.change_role(id, Api::Role.from_wire?(name) || raise Error.new("Unknown role: #{name}"))
          end
        end
        guarded { directory.set_active(id, params[:active] == "true", validate: validate) } if params[:active]?
        rest = params.reject(:role, :active)
        return rest.empty? ? find!(id) : update(id, rest, revoke_sessions, true, validate)
      end

      account = find!(id)

      # Update only provided fields, preserving existing values
      account.email = params[:email] if params[:email]?
      account.username = params[:username] if params[:username]?

      # Only update active status if explicitly provided
      if params[:active]?
        account.active = params[:active] == "true"
        account.email_verified = true unless account.active # an administrator's decision replaces a pending confirmation
      end
      account.email_verified = params[:email_verified] == "true" if params[:email_verified]?

      if params[:role]?
        account.role = (Api::Role.from_wire?(params[:role]) || raise Error.new("Unknown role: #{params[:role]}")).wire
      end

      if params[:password]?
        account.password_hash = ::Crypto::Bcrypt::Password.create(params[:password]).to_s
      end

      save(account, validate).tap do |saved|
        AccountStanding.forget(id)
        # Whoever knew the old password, or held a session opened with it, is signed out everywhere.
        # The same when the account is switched off: its open sessions must not outlive it.
        SessionRevocations.revoke_all(id) if revoke_sessions && (params[:password]? || params[:role]? || params[:active]? == "false")
      end
    end

    # Switches the account off. Like the old direct save, it does not insist that the row passes today's validation (an
    # account made under looser rules must still be switchable off); the last-administrator guard applies.
    def delete(id : Int64) : Bool
      update(id, {:active => "false"}, validate: false)
      true
    end

    def find!(id : Int64) : AccountRecord
      AccountRecord.find!(id)
    end

    # What the directory refuses, as this service's own error.
    private def guarded(& : ->) : Nil
      yield
    rescue ex : Api::Directory::LastAdmin
      raise Error.new(LAST_ADMIN)
    rescue ex : Api::Directory::Invalid | Api::Directory::NotFound
      raise Error.new(ex.message.to_s)
    end

    # Removes an account that signed up and never confirmed, once its link can no longer work. One conditional statement,
    # so an account confirmed or switched off a moment ago is left alone.
    private def drop_stale_unverified(email : String) : Nil
      # `created_at` is a date, so "expired" means made at least two calendar days ago (never less than the link's day).
      AccountRecord.delete_where do |row|
        ((row.email == email) & (row.email_verified == false) & (row.active == false)) & (CQL.raw("created_at < CURRENT_DATE - 1"))
      end
    end

    private def save(account : AccountRecord, validate : Bool) : AccountRecord
      if validate
        errors = account.validate
        raise Error.new(errors.join(", ")) unless errors.empty?
      end

      account.save
      account.reload!
      account
    end
  end
end
