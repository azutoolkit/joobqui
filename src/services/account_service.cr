# src/services/account_service.cr

module JoobQUI
  class AccountService
    class Error < Exception; end

    def create(account_create : Account::CreateRequest) : AccountRecord
      account = AccountRecord.new(
        email: account_create.email,
        username: account_create.username,
        password: account_create.password
      )

      validate_and_save(account)
    end

    def update(id : Int64, params : Hash(Symbol, String)) : AccountRecord
      account = find!(id)

      account.active = false
      account.email = params[:email] if params[:email]?
      account.username = params[:username] if params[:username]?

      if params[:password]?
        account.password_hash = Crypto::Bcrypt::Password.create(params[:password]).to_s
      end

      validate_and_save(account)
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
