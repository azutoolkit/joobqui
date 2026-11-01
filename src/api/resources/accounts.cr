module JoobQUI::Api::Resources
  # Creating an account, for the console's sign-up page, as far as `JOOBQUI_SIGNUP` allows: not at all (`closed`), with
  # a one-use invite code (`invite`), or by anyone (`open`). A new account is a viewer, unless the invite carried
  # another role. Where anyone may ask, each client is slowed down: every attempt counts (a refusal tells whether an
  # email is taken), and ten in ten minutes is all one client gets. Behind a proxy, set `JOOBQUI_CLIENT_IP_HEADER` or
  # every visitor shares one client.
  class Accounts
    def initialize(@credentials : Credentials, @policy : SignUp, @invites : Invites? = nil,
                   @throttle : LoginThrottle = LoginThrottle.shared("sign-up", 10, 10.minutes), @verify_email : Bool = false)
    end

    def routes(router : Router) : Nil
      router.post("/accounts", role: Role::Viewer, summary: "Sign up for an account, where sign-up is open or by invite", returns: OpenApi.of(Views::Account), status: 201,
        body: OpenApi.object({"email" => {type: "string"}, "username" => {type: "string"}, "password" => {type: "string"},
                              "invite" => {type: "string", description: "Required when sign-up is by invite"}}, required: ["email", "username", "password"]), errors: [429]) { |req| Endpoint.serve(Endpoints::Accounts::CreateEndpoint.new(self), req) }
    end

    def refuse_if_closed : Nil
      raise Forbidden.new("Sign-up is closed. Ask an administrator for an account.", "sign_up_closed") if @policy.closed? # not recorded: nobody can sign up, and strangers could fill the log
    end

    # Records the attempt (by the email it names, if any) and counts it against the client.
    def admit(req : Request, email : String?) : Nil
      email = email.try(&.strip.downcase)
      req.audit("account.sign_up", email.to_s, actor: email || "anonymous")

      @throttle.attempt(req.client).try { |seconds| raise TooManyRequests.new(seconds) }
    end

    def sign_up(email : String, username : String, password : String, invite_code : String?) : Views::Account
      invite = claim_invite(invite_code)
      # An invite already vouches for the person it went to; anyone else must confirm their address first.
      confirm = @verify_email && invite.nil?
      begin
        if confirm
          @credentials.sign_up_unverified(email, username, password, Role::Viewer)
        else
          @credentials.sign_up(email, username, password, invite.try(&.[1].role) || Role::Viewer)
        end
      rescue ex : Invalid
        give_back(invite) # refused, so the invite is still good
        raise ex
      end
      Views::Account.new(email.strip.downcase, confirm)
    end

    # The invite code this sign-up used up, with what it carried; nil where none is needed.
    private def claim_invite(given : String?) : {String, InviteClaim}?
      return unless @policy.invite?

      invites = @invites || raise Unavailable.new("Invites are not configured.")
      code = given || raise Forbidden.new("An invite code is required to sign up.", "invite_required")
      claim = invites.claim(code) || raise Forbidden.new("That invite code is not valid, or has been used.", "invite_required")

      {code, claim}
    end

    private def give_back(invite : {String, InviteClaim}?) : Nil
      return unless invite

      code, claim = invite
      @invites.try(&.restore(code, claim))
    rescue ex
      ::Log.for("joobqui.api").error(exception: ex) { "Could not give an invite code back" }
    end
  end
end
