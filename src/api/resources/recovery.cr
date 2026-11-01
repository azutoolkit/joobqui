module JoobQUI::Api
  # The password was changed, but the account's other sessions could not be ended, so one opened with the old password
  # may still be signed in. A distinct code lets the console say what to do: ask for a new reset.
  class SessionsNotEnded < Error
    def initialize
      super(503, "sessions_not_ended", "Your password was changed, but we could not sign out your other sessions. Request a new password reset to be sure they are ended.")
    end
  end
end

module JoobQUI::Api::Resources
  # Forgotten passwords and email confirmation, for people who cannot sign in: all four routes are public.
  #
  # Asking for a reset or a new confirmation link answers 202 with the same words for every address, and does its work
  # after answering, so neither the reply nor its timing says whether an account exists. Each client gets ten tries in
  # ten minutes across these routes (a refusal is the same for everyone), and each address three mails an hour per kind.
  # Beyond that the answer is still 202 and nothing is sent, so nobody can tell it from a mailed one or learn that the
  # address is known.
  #
  # The trade-off: whoever knows an address can use up its three mails an hour (by asking for resets he does not need),
  # so the owner's own request in that hour may send nothing. Telling them would reveal the address is known, and a
  # reset link already mailed stays good for 30 minutes, so the quota is a nuisance for the owner, not a lock-out: an
  # attacker must repeat it every hour and every attempt is recorded in the audit log.
  #
  # Reset and confirmation links carry a long random token instead of an address, which cannot be guessed, so those two
  # are limited per client only. Behind a proxy, set `JOOBQUI_CLIENT_IP_HEADER` or every visitor shares one client.
  class Recovery
    ACCEPTED = "If an account exists for that address, an email with a link to choose a new password is on its way."
    RESENT   = "If an account waits for confirmation at that address, a new confirmation email is on its way."

    def initialize(@credentials : Credentials,
                   @client_throttle : LoginThrottle = LoginThrottle.shared("recovery-client", 10, 10.minutes),
                   @email_throttle : LoginThrottle = LoginThrottle.shared("recovery-email", 3, 1.hour),
                   @resend_throttle : LoginThrottle = LoginThrottle.shared("resend-email", 3, 1.hour))
    end

    def routes(router : Router) : Nil
      router.post("/password/forgot", role: Role::Viewer, summary: "Ask for a password reset link by email") { |req| Endpoint.serve(Endpoints::Recovery::ForgotEndpoint.new(self), req) }
      router.post("/password/reset", role: Role::Viewer, summary: "Set a new password with a reset token") { |req| Endpoint.serve(Endpoints::Recovery::ResetEndpoint.new(self), req) }
      router.post("/email/verify", role: Role::Viewer, summary: "Confirm an email address with its token") { |req| Endpoint.serve(Endpoints::Recovery::VerifyEndpoint.new(self), req) }
      router.post("/email/resend", role: Role::Viewer, summary: "Send the verification email again") { |req| Endpoint.serve(Endpoints::Recovery::ResendEndpoint.new(self), req) }
    end

    # Records an attempt that names an address (or none) and counts it against the client; the address comes from the body
    # as far as it is text.
    def admit_email(req : Request, action : String, email : String?) : Nil
      email = email.try(&.strip.downcase)
      req.audit(action, email.to_s, actor: email || "anonymous")
      slow_down(req)
    end

    # The same for the routes that carry a token, not an address.
    def admit(req : Request, action : String) : Nil
      req.audit(action)
      slow_down(req)
    end

    # `email` is trimmed and lower-cased.
    def forgot(email : String) : Nil
      @credentials.request_password_reset(email) if @email_throttle.attempt(email).nil?
    end

    def resend(email : String) : Nil
      @credentials.resend_verification(email) if @resend_throttle.attempt(email).nil?
    end

    def reset(req : Request, token : String, password : String) : Nil
      @credentials.reset_password(token, password)
    rescue ex : SessionsNotEnded
      req.note.try(&.detail = "password changed, sessions not ended")
      raise ex
    end

    def verify(token : String) : Nil
      @credentials.verify_email(token)
    end

    private def slow_down(req : Request) : Nil
      @client_throttle.attempt(req.client).try { |seconds| raise TooManyRequests.new(seconds) }
    end
  end
end
