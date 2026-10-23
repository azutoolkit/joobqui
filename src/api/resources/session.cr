module JoobQUI::Api::Resources
  # Who am I, sign in, sign out.
  class Session
    def initialize(@credentials : Credentials, @throttle : LoginThrottle = LoginThrottle.shared("sign-in", 5, 5.minutes))
    end

    # Every role may ask who it is, sign in and sign out.
    def routes(router : Router) : Nil
      router.get("/session") { |req| Response.ok(Views::Session.new(req.principal.name, nil, req.principal.role.wire)) }
      router.post("/session", role: Role::Viewer) { |req| sign_in(req) }
      router.delete("/session", role: Role::Viewer) { |req| sign_out(req) }
    end

    private def sign_out(req : Request) : Response
      req.audit("session.sign_out", req.principal.name)
      @credentials.sign_out(req.context)
      Response.no_content
    end

    private def sign_in(req : Request) : Response
      user = req.string("user")
      password = req.string("password")
      # The name tried is recorded, never the password; a failure (or a throttled attempt) is recorded too.
      note = req.audit("session.sign_in", user.strip.downcase, actor: user.strip.downcase)
      attempt = "#{req.client}|#{user.downcase}"
      @throttle.retry_after(attempt).try { |seconds| raise TooManyRequests.new(seconds) }
      signed_in = @credentials.sign_in(user, password)
      unless signed_in
        @throttle.failed(attempt)
        raise Unauthenticated.new("Invalid credentials.")
      end

      note.actor = signed_in.name
      note.role = signed_in.role
      note.verified = true
      @throttle.succeeded(attempt)
      Response.ok(Views::Session.new(signed_in.name, nil, signed_in.role.wire))
    end
  end
end
