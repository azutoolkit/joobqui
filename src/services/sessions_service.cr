module JoobQUI
  class SessionsService
    # Authenticate user and create session
    # Returns true on success, false on failure
    def create(email : String, password : String) : Bool
      # Input validation - fail fast on empty inputs
      if email.blank? || password.blank?
        Log.warn &.emit("Login attempt with empty credentials", email_provided: !email.blank?)
        return false
      end

      # Normalize email for consistent lookup
      normalized_email = email.strip.downcase

      account = find_account(normalized_email)

      # Log failed lookup (potential enumeration attack)
      unless account
        Log.warn &.emit("Login failed - account not found", email: Api.clean(normalized_email, 254))
        return false
      end

      # Verify password
      unless account.authenticate(password)
        Log.warn &.emit("Login failed - invalid password", email: Api.clean(normalized_email, 254), account_id: account.id)
        return false
      end

      # Check if account is active
      unless account.active
        Log.warn &.emit("Login failed - account inactive", email: Api.clean(normalized_email, 254), account_id: account.id)
        return false
      end

      # Success - create session and log
      update_current_session(account)
      Log.info &.emit("Login successful", email: Api.clean(normalized_email, 254), account_id: account.id)
      true
    end

    private def update_current_session(account : AccountRecord)
      current_session.username = account.username
      current_session.user_id = account.id
      current_session.email = account.email
      current_session.role = account.role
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
