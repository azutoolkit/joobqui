# src/services/account_service.cr

module JoobQUI
  class AccountService
    class Error < Exception; end

    # Held while the last-administrator check and the change it guards happen, so two admins cannot demote each other.
    ADMIN_LOCK = 7_426_121_002_i64

    LAST_ADMIN = "This is the last active administrator: make another account an administrator first."

    # Emails are stored as people sign in with them: trimmed and lower-cased (`SessionsService` looks them up that way).
    # An account that is not `verified` starts inactive, until its email address is confirmed (`AccountRecovery`).
    def create(email : String, username : String, password : String, role : Api::Role = Api::Role::Viewer, verified : Bool = true) : AccountRecord
      # Validate password strength before creating account
      password_errors = AccountRecord.validate_password(password)
      raise Error.new(password_errors.join(", ")) unless password_errors.empty?

      email = email.strip.downcase
      raise Error.new("Email is already registered") if AccountRecord.find_by(email: email)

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

    def update(id : Int64, params : Hash(Symbol, String)) : AccountRecord
      account = find!(id)
      was_admin = account.active && account.access.admin?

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
        account.password_hash = Crypto::Bcrypt::Password.create(params[:password]).to_s
      end

      leaves = was_admin && (!account.active || !account.access.admin?)
      (leaves ? keeping_an_admin(id) { validate_and_save(account) } : validate_and_save(account)).tap do |saved|
        # Whoever knew the old password, or held a session opened with it, is signed out everywhere.
        SessionRevocations.revoke_all(id) if params[:password]? || params[:role]?
      end
    end

    def delete(id : Int64) : Bool
      update(id, {:active => "false"})
      true
    end

    def find!(id : Int64) : AccountRecord
      AccountRecord.find!(id)
    end

    # Runs the change only while another active administrator remains, and holds the lock until it is saved.
    private def keeping_an_admin(id : Int64, & : -> AccountRecord) : AccountRecord
      JOOBQ_DB.exec_query do |connection|
        connection.exec("SELECT pg_advisory_lock($1)", ADMIN_LOCK)
        begin
          others = connection.scalar("SELECT COUNT(*) FROM accounts WHERE role = 'admin' AND active AND id <> $1", id).as(Int64)
          raise Error.new(LAST_ADMIN) if others == 0

          yield
        ensure
          connection.exec("SELECT pg_advisory_unlock($1)", ADMIN_LOCK)
        end
      end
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
