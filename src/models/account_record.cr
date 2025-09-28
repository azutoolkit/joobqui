require "cql"
require "crypto/bcrypt/password"

module JoobQUI
  struct AccountRecord
    include CQL::Model(Int64)
    db_context schema: JOOBQ_DB, table: :accounts

    # Properties
    property id : Int64?
    property email : String
    property password_hash : String
    property username : String
    property active : Bool = true
    property created_at : Time = Time.utc
    property updated_at : Time = Time.utc

    def initialize(@email : String, @username : String, password : String)
      @password_hash = Crypto::Bcrypt::Password.create(password).to_s
    end

    # Validations
    def validate
      errors = [] of String
      errors << "Email is required" if email.blank?
      errors << "Invalid email format" unless valid_email?(email)
      errors << "Username is required" if username.blank?
      errors
    end

    def authenticate(password : String) : Bool
      bcrypt_password = Crypto::Bcrypt::Password.new(password_hash)
      bcrypt_password.verify(password)
    end

    private def valid_email?(email : String) : Bool
      if email =~ /\A[\w+\-.]+@[a-z\d\-]+(\.[a-z\d\-]+)*\.[a-z]+\z/i
        true
      else
        false
      end
    end
  end
end
