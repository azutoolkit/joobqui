module JoobQUI::Api::Resources
  # The recovery codes, shown once: only their hashes are kept.
  record RecoveryCodes, recovery_codes : Array(String) do
    include JSON::Serializable
  end

  # What an admin's reset did.
  record MfaReset, reset : Bool, sessions_ended : Bool do
    include JSON::Serializable
  end

  # Two-factor authentication (TOTP) for the signed-in account, and an admin's reset of someone else's.
  #
  # Every route here is for a person signed in with a session: a token belongs to no one who could hold a phone. While the
  # account has to enrol (`JOOBQUI_MFA_REQUIRED_ROLES`) only `GET /mfa`, `POST /mfa/setup` and `POST /mfa/enable` work
  # (the handler enforces it). Nothing secret reaches the audit log: the secret and the codes appear in answers only.
  class TwoFactor
    def initialize(@service : Mfa::Service, @credentials : Credentials,
                   @password_throttle : LoginThrottle = LoginThrottle.shared("mfa-password", 5, 5.minutes))
    end

    def routes(router : Router) : Nil
      tag = "Two-factor authentication"
      router.get("/mfa", summary: "Whether two-factor authentication is on for this account", tag: tag, returns: OpenApi.of(Mfa::Status)) { |req| Endpoint.serve(Endpoints::TwoFactor::StatusEndpoint.new(self), req) }
      router.post("/mfa/setup", role: Role::Viewer, summary: "Start enrolling: a secret and an otpauth address for an authenticator app, shown once", tag: tag, returns: OpenApi.of(Mfa::Setup), errors: [409]) { |req| Endpoint.serve(Endpoints::TwoFactor::SetupEndpoint.new(self), req) }
      router.post("/mfa/enable", role: Role::Viewer, summary: "Turn two-factor authentication on with a code from the app; answers the recovery codes, shown once", tag: tag,
        returns: OpenApi.of(RecoveryCodes), body: OpenApi.object({"code" => {type: "string"}}, required: ["code"]), errors: [401, 409, 429]) { |req| Endpoint.serve(Endpoints::TwoFactor::EnableEndpoint.new(self), req) }
      router.post("/mfa/disable", role: Role::Viewer, summary: "Turn two-factor authentication off (needs the password and a code or recovery code)", tag: tag,
        status: 204, body: OpenApi.object({"code" => {type: "string"}, "password" => {type: "string"}}, required: ["code", "password"]), errors: [401, 429]) { |req| Endpoint.serve(Endpoints::TwoFactor::DisableEndpoint.new(self), req) }
      router.post("/mfa/recovery-codes", role: Role::Viewer, summary: "Replace the recovery codes (needs a valid code); answers the new ones, shown once", tag: tag,
        returns: OpenApi.of(RecoveryCodes), body: OpenApi.object({"code" => {type: "string"}}, required: ["code"]), errors: [401, 409, 429]) { |req| Endpoint.serve(Endpoints::TwoFactor::RecoveryCodesEndpoint.new(self), req) }
      router.post("/users/:id/mfa/reset", role: Role::Admin, summary: "Reset another account's two-factor authentication and end its sessions", tag: tag, returns: OpenApi.of(MfaReset)) { |req| Endpoint.serve(Endpoints::TwoFactor::ResetEndpoint.new(self), req) }
    end

    def status(principal : Principal) : Mfa::Status
      @service.status(account(principal), principal.role)
    end

    def setup(req : Request) : Mfa::Setup
      id = account(req.principal)
      req.audit("mfa.setup", req.principal.name)
      @service.setup(id, req.principal.name)
    end

    def enable(req : Request, code : String) : RecoveryCodes
      id = account(req.principal)
      note = req.audit("mfa.enable", req.principal.name)
      codes = @service.enable(id, code)
      @credentials.mfa_enrolled(req.context)
      note.detail = "#{codes.size} recovery codes issued"
      RecoveryCodes.new(codes)
    end

    def disable(req : Request, code : String, password : String) : Nil
      id = account(req.principal)
      req.audit("mfa.disable", req.principal.name, critical: true)
      # A role that must have the factor cannot turn it off; an admin's reset is the way out (it makes the account enrol again).
      raise Forbidden.new("Accounts with the #{req.principal.role.wire} role must keep two-factor authentication on.", "mfa_required_for_role") if @service.required?(req.principal.role)

      @password_throttle.retry_after(id.to_s).try { |seconds| raise TooManyRequests.new(seconds) }
      unless @credentials.password_matches?(id, password)
        @password_throttle.failed(id.to_s)
        raise Unauthenticated.new("That password is not right.")
      end

      @password_throttle.succeeded(id.to_s)
      @service.disable(id, code)
    end

    def regenerate_recovery_codes(req : Request, code : String) : RecoveryCodes
      id = account(req.principal)
      note = req.audit("mfa.recovery_codes", req.principal.name)
      codes = @service.regenerate(id, code)
      note.detail = "#{codes.size} recovery codes issued; the old ones no longer work"
      RecoveryCodes.new(codes)
    end

    def reset(req : Request, account_id : String) : MfaReset
      Api.require_admin_session(req.principal)
      id = account_id.to_i64? || raise NotFound.new("No such account")
      note = req.audit("mfa.reset", "account #{id}", critical: true)
      removed, ended = @service.reset(id)
      raise NotFound.new("No such account") unless removed

      note.detail = ended ? "factor removed, sessions ended" : "factor removed, sessions NOT ended (Redis did not answer)"
      MfaReset.new(true, ended)
    end

    # The account behind the session. A token (or the environment's) has none to protect with a phone.
    def account(principal : Principal) : Int64
      (principal.cookie ? principal.account_id : nil) || raise Forbidden.new("Two-factor authentication belongs to a signed-in account; use the console, not a token.", "mfa_needs_session")
    end
  end
end
