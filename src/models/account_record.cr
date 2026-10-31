require "./persistence/atomic_writes"

require "cql"
require "crypto/bcrypt/password"

module JoobQUI
  struct AccountRecord
    include CQL::ActiveRecord::Model(Int64)
    include AtomicWrites
    # Profile saves must not overwrite a concurrent MFA/SSO or role-lock change.
    include CQL::ActiveRecord::DirtyTracking
    db_context schema: JOOBQ_DB, table: :accounts

    # Password requirements
    MIN_PASSWORD_LENGTH =   8
    MAX_EMAIL_LENGTH    = 254
    MAX_PASSWORD_BYTES  =  72 # bcrypt reads no more than this, and Crystal's refuses a longer password

    # Properties
    property id : Int64?
    property email : String = ""
    property password_hash : String = ""
    property username : String = ""
    property active : Bool = true
    # Whether the address was confirmed; an account made with `JOOBQUI_REQUIRE_EMAIL_VERIFICATION` is inactive until it is.
    property email_verified : Bool = true
    property role : String = "viewer"
    property role_locked : Bool = false
    property oidc_issuer : String?
    property oidc_subject : String?
    property mfa_secret : String?
    property mfa_enabled : Bool = false
    property mfa_last_step : Int64?

    has_many :tokens, TokenRecord, foreign_key: :created_by_account_id
    has_many :recovery_codes, MfaRecoveryCodeRecord, foreign_key: :account_id

    property created_at : Time = Time.utc
    property updated_at : Time = Time.utc

    def initialize(@email : String, @username : String, password : String, role : Api::Role = Api::Role::Viewer)
      @password_hash = ::Crypto::Bcrypt::Password.create(password).to_s
      @role = role.wire
    end

    # What this account may do; a role the app does not know is the least.
    def access : Api::Role
      Api::Role.from_wire?(role) || Api::Role::Viewer
    end

    # Validates password strength before creating account
    # Call this before initializing AccountRecord
    def self.validate_password(password : String) : Array(String)
      errors = [] of String

      if password.nil? || password.empty?
        errors << "Password is required"
        return errors
      end

      if password.size < MIN_PASSWORD_LENGTH
        errors << "Password must be at least #{MIN_PASSWORD_LENGTH} characters"
      end

      if password.bytesize > MAX_PASSWORD_BYTES
        errors << "Password must be at most #{MAX_PASSWORD_BYTES} bytes"
      end

      unless password =~ /[A-Z]/
        errors << "Password must contain at least one uppercase letter"
      end

      unless password =~ /[a-z]/
        errors << "Password must contain at least one lowercase letter"
      end

      unless password =~ /\d/
        errors << "Password must contain at least one number"
      end

      unless password =~ /[!@#$%^&*()_+\-=\[\]{}|;:,.<>?]/
        errors << "Password must contain at least one special character"
      end

      errors
    end

    # Validations
    def validate
      errors = [] of String
      errors << "Email is required" if email.blank?
      errors << "Email is too long (maximum #{MAX_EMAIL_LENGTH} characters)" if email.size > MAX_EMAIL_LENGTH
      errors << "Invalid email format" unless valid_email?(email)
      errors << "Username is required" if username.blank?
      errors << "Username must be 3-30 characters" unless username.size.in?(3..30)
      errors << "Username can only contain letters, numbers, and underscores" unless valid_username?(username)
      errors
    end

    def authenticate(password : String) : Bool
      bcrypt_password = ::Crypto::Bcrypt::Password.new(password_hash)
      bcrypt_password.verify(password)
    end

    private def valid_email?(email : String) : Bool
      return false if email.size > MAX_EMAIL_LENGTH

      # RFC 5322 simplified pattern
      if email =~ /\A[a-zA-Z0-9.!#$%&'*+\/=?^_`{|}~-]+@[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*\z/
        true
      else
        false
      end
    end

    private def valid_username?(username : String) : Bool
      !!(username =~ /\A[a-zA-Z0-9_]+\z/)
    end
  end
end
