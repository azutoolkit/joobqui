module JoobQUI::Api::Resources
  # Forgotten passwords and email confirmation, for people who cannot sign in: all three routes are public.
  #
  # Asking for a reset answers 202 with the same words for every address, and does its work after answering, so
  # neither the reply nor its timing says whether an account exists. Each client gets ten tries in ten minutes across
  # these routes (a refusal is the same for everyone), and each address three reset mails an hour; beyond that the
  # answer is still 202, so nobody can tell it from a mailed one or learn that the address is known. Reset and
  # confirmation links carry a long random token instead of an address, which cannot be guessed, so those two are
  # limited per client only. Behind a proxy, set `JOOBQUI_CLIENT_IP_HEADER` or every visitor shares one client.
  class Recovery
    ACCEPTED = "If an account exists for that address, an email with a link to choose a new password is on its way."

    def initialize(@credentials : Credentials,
                   @client_throttle : LoginThrottle = LoginThrottle.shared("recovery-client", 10, 10.minutes),
                   @email_throttle : LoginThrottle = LoginThrottle.shared("recovery-email", 3, 1.hour))
    end

    def routes(router : Router) : Nil
      router.post("/password/forgot", role: Role::Viewer) { |req| forgot(req) }
      router.post("/password/reset", role: Role::Viewer) { |req| reset(req) }
      router.post("/email/verify", role: Role::Viewer) { |req| verify(req) }
    end

    private def forgot(req : Request) : Response
      slow_down(req)
      email = req.string("email").strip.downcase
      @credentials.request_password_reset(email) if @email_throttle.attempt(email).nil?
      Response.new(202, {message: ACCEPTED}.to_json)
    end

    private def reset(req : Request) : Response
      slow_down(req)
      @credentials.reset_password(req.string("token"), req.string("password"))
      Response.no_content
    end

    private def verify(req : Request) : Response
      slow_down(req)
      @credentials.verify_email(req.string("token"))
      Response.no_content
    end

    private def slow_down(req : Request) : Nil
      @client_throttle.attempt(req.client).try { |seconds| raise TooManyRequests.new(seconds) }
    end
  end
end
