# src/services/account_service.cr

module JoobQUI
  class AccountService
    class Error < Exception; end

    # Emails are stored as people sign in with them: trimmed and lower-cased (`SessionsService` looks them up that way).
    def create(email : String, username : String, password : String, role : Api::Role = Api::Role::Viewer) : AccountRecord
      # Validate password strength before creating account
      password_errors = AccountRecord.validate_password(password)
      raise Error.new(password_errors.join(", ")) unless password_errors.empty?

      email = email.strip.downcase
      raise Error.new("Email is already registered") if AccountRecord.find_by(email: email)

      account = AccountRecord.new(email: email, username: username.strip, password: password, role: role)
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

    # `revoke_sessions: false` leaves ending the sessions to the caller, who does it once its transaction has committed.
    def update(id : Int64, params : Hash(Symbol, String), revoke_sessions : Bool = true) : AccountRecord
      account = find!(id)

      # Update only provided fields, preserving existing values
      account.email = params[:email] if params[:email]?
      account.username = params[:username] if params[:username]?

      # Only update active status if explicitly provided
      if params[:active]?
        account.active = params[:active] == "true"
      end

      if params[:role]?
        account.role = (Api::Role.from_wire?(params[:role]) || raise Error.new("Unknown role: #{params[:role]}")).wire
      end

      if params[:password]?
        account.password_hash = ::Crypto::Bcrypt::Password.create(params[:password]).to_s
      end

      validate_and_save(account).tap do |saved|
        AccountStanding.forget(id)
        # Whoever knew the old password, or held a session opened with it, is signed out everywhere.
        # The same when the account is switched off: its open sessions must not outlive it.
        SessionRevocations.revoke_all(id) if revoke_sessions && (params[:password]? || params[:role]? || params[:active]? == "false")
      end
    end

    def delete(id : Int64) : Bool
      account = find!(id)
      account.active = false
      account.save
      true
    end

    def find!(id : Int64) : AccountRecord
      AccountRecord.find!(id)
    end

    private def validate_and_save(account : AccountRecord) : AccountRecord
      errors = account.validate
      raise Error.new(errors.join(", ")) unless errors.empty?

      account.save
      account.reload!
      account
    end
  end
end
