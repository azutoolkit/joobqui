module JoobQUI::Api::Resources
  # Single sign-on through OpenID Connect (see `Sso::Flow`). Both routes are for browsers: the first sends the browser to the
  # provider, the second is where the provider sends it back, and each answers with a redirect.
  #
  # A refusal is a redirect to the console's sign-in page with `?sso_error=<word>`, not a JSON error: nobody reads JSON in the
  # middle of a redirect. The word is coarse (`denied`, `unverified`, `unavailable`, `failed`); the audit log has the precise
  # reason, as one of a fixed set of words and never as text from the provider, tokens or codes.
  class SingleSignOn
    LOGIN = "/ui/login"
    HOME  = "/ui/"
    # Reasons that are a decision about the person, not a fault; they are recorded as `denied`.
    POLICY = %w[domain unmapped inactive email_exists no_account last_admin unverified]

    def initialize(@flow : Sso::Flow, @credentials : Credentials, @audit : AuditLog,
                   @start_throttle : LoginThrottle = LoginThrottle.shared("sso-start", 60, 10.minutes),
                   @callback_throttle : LoginThrottle = LoginThrottle.shared("sso-callback", 120, 10.minutes))
    end

    def routes(router : Router) : Nil
      tag = "Single sign-on"
      router.get("/auth/oidc/start", role: Role::Viewer, summary: "Begin single sign-on: redirects to the identity provider", tag: tag, status: 302, errors: [429, 503],
        description: "Meant for a browser. Keeps a one-time state, nonce and PKCE verifier for ten minutes and ties them to this browser with a cookie.") { |req| Endpoint.serve(Endpoints::SingleSignOn::StartEndpoint.new(self), req) }
      router.get("/auth/oidc/callback", role: Role::Viewer, summary: "Where the identity provider sends the browser back; signs the person in and redirects to the console", tag: tag, status: 302, errors: [429],
        query: {"code" => "The authorization code", "state" => "The state from the start", "error" => "The provider's error code, if it refused"},
        description: "Meant for a browser. A refusal redirects to the sign-in page with `sso_error`.") { |req| Endpoint.serve(Endpoints::SingleSignOn::CallbackEndpoint.new(self), req) }
    end

    # Where to send the browser: the provider.
    def start(req : Request) : String
      @start_throttle.attempt(Api.client_network(req.client)).try { |seconds| raise TooManyRequests.new(seconds) }
      started = begin
        @flow.start
      rescue ex : Sso::Refusal
        req.audit("sso.start", "", "the provider is not answering", actor: "anonymous").outcome = "failure"
        raise Unavailable.new("Single sign-on is not available right now; try again, or sign in with a password.")
      end

      set_binding(req, started.binding)
      started.url
    end

    # Where to send the browser: the console, or its sign-in page when the sign-in was refused.
    def callback(req : Request) : String
      note = req.audit("sso.sign_in", "", actor: "anonymous")
      @callback_throttle.attempt(Api.client_network(req.client)).try { |seconds| raise TooManyRequests.new(seconds) }
      binding = req.context.request.cookies[Sso::Flow::COOKIE]?.try(&.value)
      clear_binding(req) # the flow is over whichever way it ends

      signed = nil.as(Sso::SignedIn?)
      result = nil.as(SignedIn?)
      begin
        signed = @flow.finish(req.text("code"), req.text("state"), req.text("error"), binding)
        result = @credentials.sign_in_sso(signed.person, signed.after)
      rescue ex : Sso::Refusal
        return refuse(note, ex.reason, ex.email)
      rescue ex : Forbidden
        # The account was switched off between the check and the sign-in: the person's doing, not an outage.
        return refuse(note, "inactive", signed.try(&.person.email))
      rescue ex
        # Redis, the database: not the person's doing, and nothing the audit row may repeat.
        Handler::Log.error(exception: ex) { "Single sign-on could not finish: #{ex.class}" }
        return refuse(note, "unavailable", nil)
      end

      signed = signed.not_nil!
      result = result.not_nil!
      person = signed.person
      note.actor = result.name
      note.target = person.email
      note.role = result.role
      note.verified = true
      note.detail = describe(signed)
      record_side_effects(req, signed)
      # A role that must have a second factor and has none goes to set it up (the session allows nothing else).
      result.enrolling ? "#{HOME}security" : HOME
    end

    # What happened, in words fixed here.
    private def describe(signed : Sso::SignedIn) : String
      text = case signed.how
             when "created" then "account created on first sign-in"
             when "linked"  then "account linked to the provider's subject by verified email"
             else                "known subject"
             end
      signed.role_from ? "#{text}; role #{signed.role_from.not_nil!.wire} -> #{signed.person.role.wire} from the provider's groups" : text
    end

    # An account made, linked or given another role by a sign-in is an account change in its own right: it gets its own row.
    private def record_side_effects(req : Request, signed : Sso::SignedIn) : Nil
      actor = "sso:#{Api.clean(signed.person.email, 254)}"
      client = req.client
      request_id = req.context.response.headers["X-Request-Id"]? || ""
      person = signed.person
      case signed.how
      when "created" then @audit.record(actor, person.role.wire, client, "account.create", person.email, "just-in-time, #{person.role.wire}", "success", request_id)
      when "linked"  then @audit.record(actor, person.role.wire, client, "account.sso_link", person.email, "linked by verified email", "success", request_id)
      end
      signed.role_from.try { |before| @audit.record(actor, person.role.wire, client, "account.role", person.email, "#{before.wire} -> #{person.role.wire} (provider groups); sessions ended", "success", request_id) }
    end

    private def refuse(note : AuditNote, reason : String, email : String?) : String
      clean = email.try { |text| Api.clean(text, 254) }
      note.actor = clean.presence || "anonymous"
      note.target = clean || ""
      note.detail = "refused: #{reason}"
      note.outcome = POLICY.includes?(reason) ? "denied" : "failure"
      code = if reason == "unverified"
               "unverified"
             elsif reason == "provider" || reason == "unavailable"
               "unavailable"
             elsif POLICY.includes?(reason)
               "denied"
             else
               "failed"
             end
      "#{LOGIN}?sso_error=#{code}"
    end

    # Ties the flow to this browser: a callback that arrives in another browser has no such cookie. SameSite=Lax because
    # the provider sends the browser back with a top-level navigation, which Lax allows and Strict would not.
    private def set_binding(req : Request, value : String) : Nil
      req.context.response.cookies << HTTP::Cookie.new(Sso::Flow::COOKIE, value, path: "/api/v1/auth/oidc", max_age: Sso::Flow::STATE_TTL.seconds,
        secure: @flow.config.secure_cookie?, http_only: true, samesite: HTTP::Cookie::SameSite::Lax)
    end

    private def clear_binding(req : Request) : Nil
      req.context.response.cookies << HTTP::Cookie.new(Sso::Flow::COOKIE, "", path: "/api/v1/auth/oidc", max_age: 0.seconds,
        secure: @flow.config.secure_cookie?, http_only: true, samesite: HTTP::Cookie::SameSite::Lax)
    end
  end
end
