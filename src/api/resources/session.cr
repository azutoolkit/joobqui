module JoobQUI::Api::Resources
  # Who am I, sign in, sign out.
  class Session
    def initialize(@credentials : Credentials, @throttle : LoginThrottle = LoginThrottle.new)
    end

    def routes(router : Router) : Nil
      router.get("/session") { |req| Response.ok(Views::Session.new(req.principal.name, nil)) }
      router.post("/session") { |req| sign_in(req) }
      router.delete("/session") { |req| (@credentials.sign_out(req.context); Response.no_content) }
    end

    private def sign_in(req : Request) : Response
      user = req.string("user")
      password = req.string("password")
      attempt = "#{req.client}|#{user.downcase}"
      @throttle.retry_after(attempt).try { |seconds| raise TooManyRequests.new(seconds) }
      name = @credentials.sign_in(user, password)
      unless name
        @throttle.failed(attempt)
        raise Unauthenticated.new("Invalid credentials.")
      end

      @throttle.succeeded(attempt)
      Response.ok(Views::Session.new(name, nil))
    end
  end
end
