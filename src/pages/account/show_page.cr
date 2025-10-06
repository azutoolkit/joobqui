module JoobQUI
  class Account::ShowPage
    include Response
    include Templates::Renderable

    @account_service : AccountService = AccountService.new

    def initialize(@account_id : Int64)
    end

    def render
      view data: load_account_data
    end

    private def load_account_data
      begin
        # Check if user is authenticated and can access this account
        current_session = JoobQUI.session.current_session
        unless current_session.authenticated?
          return {
            account: nil,
            error: "Authentication required"
          }
        end

        # For now, users can only view their own account
        # In the future, this could be extended for admin users
        unless current_session.user_id == @account_id
          return {
            account: nil,
            error: "Access denied - you can only view your own account"
          }
        end

        account = @account_service.find!(@account_id)
        {
          account: account,
          account_id: account.id,
          username: account.username,
          email: account.email,
          created_at: account.created_at,
          updated_at: account.updated_at,
          active: account.active,
          gravatar_url: generate_gravatar_url(account.email)
        }
      rescue e : Exception
        {
          account: nil,
          error: "Account not found or access denied"
        }
      end
    end

    private def generate_gravatar_url(email : String, size : Int32 = 64) : String
      if email.size > 0 && size > 0
        gravatar = Digest::MD5.hexdigest(email.downcase)
        "https://www.gravatar.com/avatar/#{gravatar}.png?s=#{size}&d=identicon"
      else
        "https://www.gravatar.com/avatar?d=identicon&s=#{size}"
      end
    end
  end
end
