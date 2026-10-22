# src/services/account_service.cr

module JoobQUI
  class AccountService
    class Error < Exception; end

    def create(account_create : Account::CreateRequest) : AccountRecord
      # Validate password strength before creating account
      password_errors = AccountRecord.validate_password(account_create.password)
      raise Error.new(password_errors.join(", ")) unless password_errors.empty?

      account = AccountRecord.new(
        email: account_create.email,
        username: account_create.username,
        password: account_create.password
      )

      validate_and_save(account)
    end

    def update(id : Int64, params : Hash(Symbol, String)) : AccountRecord
      account = find!(id)

      # Update only provided fields, preserving existing values
      account.email = params[:email] if params[:email]?
      account.username = params[:username] if params[:username]?

      # Only update active status if explicitly provided
      if params[:active]?
        account.active = params[:active] == "true"
      end

      if params[:password]?
        account.password_hash = Crypto::Bcrypt::Password.create(params[:password]).to_s
      end

      validate_and_save(account).tap do |saved|
        # Whoever knew the old password, or held a session opened with it, is signed out everywhere.
        SessionRevocations.revoke_all(id) if params[:password]?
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
