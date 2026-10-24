module JoobQUI
  class SessionsService
    # A hash nobody has the password of, checked when there is no account to check against.
    DUMMY_HASH = ::Crypto::Bcrypt::Password.create(Random::Secure.hex(16))

    # Authenticate user and create session
    # Returns true on success, false on failure
    def create(email : String, password : String) : Bool
      account = authenticate(email, password) || return false

      # Success - create session and log
      establish(account)
      true
    end

    # The account these credentials belong to, or nil: the password is right and the account is active. Signs nobody in
    # (`establish` does), so a sign-in that needs a second factor can stop here.
    def authenticate(email : String, password : String) : AccountRecord?
      # Input validation - fail fast on empty inputs
      if email.blank? || password.blank?
        Log.warn &.emit("Login attempt with empty credentials", email_provided: !email.blank?)
        return
      end

      # Normalize email for consistent lookup
      normalized_email = email.strip.downcase

      account = find_account(normalized_email)

      # Log failed lookup (potential enumeration attack)
      unless account
        Log.warn &.emit("Login failed - account not found", email: Api.clean(normalized_email, 254))
        # Costs what a wrong password costs, so the time does not tell whether the address has an account.
        DUMMY_HASH.verify(password) rescue nil
        return
      end

      # Verify password
      unless account.authenticate(password)
        Log.warn &.emit("Login failed - invalid password", email: Api.clean(normalized_email, 254), account_id: account.id)
        return
      end

      # Check if account is active
      unless account.active
        Log.warn &.emit("Login failed - account inactive", email: Api.clean(normalized_email, 254), account_id: account.id)
        return
      end

      account
    end

    # Opens the session for an account that has proved who it is. `enrolling` limits it to setting up a second factor.
    # The session gets a new id: one a visitor had before signing in (planted, or seen) must not become the signed-in one.
    # `not_before` (unix ms) is an instant after which the session must count as begun (see `UserSession#signed_in_after`).
    def establish(account : AccountRecord, enrolling : Bool = false, not_before : Int64? = nil) : Nil
      current = current_session
      current.username = account.username
      current.user_id = account.id
      current.email = account.email
      current.role = account.role
      current.mfa_enrolling = enrolling
      not_before.try { |ms| current.signed_in_after(ms) }
      JoobQUI.session.regenerate_id
      Log.info &.emit("Login successful", email: Api.clean(account.email, 254), account_id: account.id)
    end

    private def find_account(email : String) : AccountRecord?
      AccountRecord.find_by!(email: email)
    rescue
      nil
    end

    private def current_session
      JoobQUI.session.current_session
    end
  end
end
