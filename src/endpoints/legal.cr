module JoobQUI
  class Legal::Terms
    include Endpoint(Request, TermsPage)
    get "/terms"

    def call : TermsPage
      TermsPage.new
    end
  end

  class Legal::Privacy
    include Endpoint(Request, PrivacyPage)
    get "/privacy"

    def call : PrivacyPage
      PrivacyPage.new
    end
  end

  class Legal::Eula
    include Endpoint(Request, EulaPage)
    get "/eula"

    def call : EulaPage
      EulaPage.new
    end
  end
end
