module JoobQUI::Api::Resources
  # Who am I, sign in, sign out.
  #
  # With a second factor on the account (`Mfa`) signing in takes two steps: `POST /session` answers 401 `mfa_required`
  # with a challenge good for five minutes and one use, and `POST /session/mfa` trades the challenge and a code for the
  # session.
  class Session
    def initialize(@credentials : Credentials, @throttle : LoginThrottle = LoginThrottle.shared("sign-in", 5, 5.minutes),
                   @mfa : Mfa::Service? = nil, @challenges : LoginThrottle = LoginThrottle.shared("mfa-challenge-open", 10, 5.minutes))
    end

    # Every role may ask who it is, sign in and sign out.
    def routes(router : Azu::Router) : Nil
      router.endpoint(Endpoints::Session::ShowEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Session::SignInEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Session::FinishMfaEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::Session::SignOutEndpoint.new(self), prefix: Handler::PREFIX)
    end

    def sign_out(req : Request) : Nil
      req.audit("session.sign_out", req.principal.name)
      @credentials.sign_out(req.context)
    end

    def sign_in(req : Request, user : String, password : String) : Views::Session
      # The name tried is recorded, never the password; a failure (or a throttled attempt) is recorded too.
      note = req.audit("session.sign_in", user.strip.downcase, actor: user.strip.downcase)
      attempt = "#{req.client}|#{user.downcase}"
      @throttle.retry_after(attempt).try { |seconds| raise TooManyRequests.new(seconds) }
      step = @credentials.begin_sign_in(user, password)
      unless step
        @throttle.failed(attempt)
        raise Unauthenticated.new("Invalid credentials.")
      end

      @throttle.succeeded(attempt)
      if step.is_a?(MfaNeeded)
        mfa = @mfa || raise Unavailable.new("Two-factor authentication is not available.")
        # Each right password opens a challenge that lives five minutes; an account gets only so many (whoever knows the password
        # could otherwise fill Redis, and the second step's throttles, with them).
        @challenges.attempt(step.account_id.to_s).try { |seconds| raise TooManyRequests.new(seconds) }
        # The password was right, so the attempt did not fail; the sign-in is not done until the code is. It is recorded as
        # it happened, and `session.mfa` records the end.
        note.outcome = "success"
        note.detail = "password accepted; second factor required"
        raise Mfa::Required.new(mfa.open_challenge(step.account_id), Mfa::Service::CHALLENGE_TTL)
      end

      note.actor = step.name
      note.role = step.role
      note.verified = true
      note.detail = "must set up two-factor authentication" if step.enrolling
      Views::Session.new(step.name, nil, step.role.wire, step.enrolling)
    end

    # The second-factor service, or the 404 of a server without one.
    def mfa : Mfa::Service
      @mfa || raise NotFound.new("Two-factor authentication is not available.")
    end

    def finish_mfa(req : Request, challenge : String, code : String) : Views::Session
      mfa = self.mfa
      note = req.audit("session.mfa", "", actor: "anonymous")
      mfa.account_of(challenge).try { |id| note.target = "account #{id}" }
      account_id, verified = mfa.complete(challenge, code, req.client)
      signed_in = @credentials.finish_mfa_sign_in(account_id) || raise Unauthenticated.new("This account cannot sign in.")

      note.actor = signed_in.name
      note.target = signed_in.name
      note.role = signed_in.role
      note.verified = true
      note.detail = verified.how == "recovery" ? "recovery code used, #{verified.recovery_left} left" : "one-time code"
      Views::Session.new(signed_in.name, nil, signed_in.role.wire, signed_in.enrolling)
    end
  end
end
