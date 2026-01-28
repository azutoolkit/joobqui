module JoobQUI
  class Onboarding::Index
    include Endpoint(Request, IndexPage)
    get "/onboarding"

    def call : IndexPage
      session = JoobQUI.session.current_session
      unless session.authenticated?
        redirect to: "/sessions/new?redirect_to=/onboarding", status: 302
        return IndexPage.new(nil, nil)
      end

      user_id = session.user_id
      account = user_id ? AccountRecord.query.where(id: user_id).first : nil
      subscription = user_id ? SubscriptionRecord.find_by_account(user_id) : nil

      IndexPage.new(account, subscription)
    end
  end
end
