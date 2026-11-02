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

    def routes(router : Azu::Router) : Nil
      router.endpoint(Endpoints::TwoFactor::StatusEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::TwoFactor::SetupEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::TwoFactor::EnableEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::TwoFactor::DisableEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::TwoFactor::RecoveryCodesEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::TwoFactor::ResetEndpoint.new(self), prefix: Handler::PREFIX)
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
