module JoobQUI
  class Password::Forgot
    include Azu::Endpoint(Request, ForgotPage)
    get "/password/forgot"

    def call : ForgotPage
      ForgotPage.new
    end
  end

  class Password::Recover
    include Azu::Endpoint(Request, RecoverPage)
    get "/password/recover"


    def call : RecoverPage
      RecoverPage.new
    end
  end

end
