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
      router.post("/password/forgot", role: Role::Viewer, summary: "Ask for a password reset link by email") { |req| forgot(req) }
      router.post("/password/reset", role: Role::Viewer, summary: "Set a new password with a reset token") { |req| reset(req) }
      router.post("/email/verify", role: Role::Viewer, summary: "Confirm an email address with its token") { |req| verify(req) }
      router.post("/email/resend", role: Role::Viewer, summary: "Send the verification email again") { |req| resend(req) }
    end

    private def forgot(req : Request) : Response
      email = req.optional_string("email").try(&.strip.downcase)
      req.audit("password.forgot", email.to_s, actor: email || "anonymous")
      slow_down(req)
      email = req.string("email").strip.downcase
      @credentials.request_password_reset(email) if @email_throttle.attempt(email).nil?
      Response.new(202, {message: ACCEPTED}.to_json)
    end

    private def resend(req : Request) : Response
      email = req.optional_string("email").try(&.strip.downcase)
      req.audit("email.resend", email.to_s, actor: email || "anonymous")
      slow_down(req)
      email = req.string("email").strip.downcase
      @credentials.resend_verification(email) if @resend_throttle.attempt(email).nil?
      Response.new(202, {message: RESENT}.to_json)
    end

    private def reset(req : Request) : Response
      note = req.audit("password.reset")
      slow_down(req)
      @credentials.reset_password(req.string("token"), req.string("password"))
      Response.no_content
    rescue ex : SessionsNotEnded
      note.try(&.detail = "password changed, sessions not ended")
      raise ex
    end

    private def verify(req : Request) : Response
      req.audit("email.verify")
      slow_down(req)
      @credentials.verify_email(req.string("token"))
      Response.no_content
    end

    private def slow_down(req : Request) : Nil
      @client_throttle.attempt(req.client).try { |seconds| raise TooManyRequests.new(seconds) }
    end
  end
end
