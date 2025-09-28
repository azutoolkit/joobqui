module JoobQUI
  class SessionsService
    def create(email : String, password : String) : Bool
      account = account(email)
      return false unless account.try(&.authenticate(password))
      update_current_session(account)
      true
    end

    private def update_current_session(account : AccountRecord)
      current_session.username = account.username
      current_session.user_id = account.id
      current_session.email = account.email
    end

    private def account(email) : AccountRecord?
      account_record = AccountRecord.find_by!(email: email)
      account_record
    end

    private def current_session
      JoobQUI.session.current_session
    end
  end
end
