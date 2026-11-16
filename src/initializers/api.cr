module JoobQUI
  # Signing in through the existing account system, so API sessions are ordinary app sessions.
  class AccountCredentials < Api::Credentials
    # `sso_only` closes password sign-in to every account but admins' (`JOOBQUI_OIDC_ONLY`). `required` is the roles that
    # must have a second factor (`JOOBQUI_MFA_REQUIRED_ROLES`). `sso_exempt` (`JOOBQUI_MFA_SSO_EXEMPT`) lets single sign-on
    # sessions of those roles skip the requirement, on the footing that the identity provider has its own second factor.
    def initialize(@mfa : Api::Mfa::Store = PgMfaStore.new, @sso_only : Bool = false,
                   @required : -> Array(Api::Role) = -> { Api::Mfa::Service.required_from_env }, @sso_exempt : Bool = false)
    end

    def sign_in(user : String, password : String) : Api::SignedIn?
      begin_sign_in(user, password).as?(Api::SignedIn)
    end

    # The password, then the policies that follow from it. An account with a second factor gets no session here: the caller
    # asks for the code (`finish_mfa_sign_in`). One whose role must have a factor and has none gets a session that can only
    # set one up.
    #
    # When single sign-on is the only way in, a password works only for admins. A refused account gets the answer a wrong
    # password gets (and counts against the same throttle), so the answer does not say whether the password was right.
    def begin_sign_in(user : String, password : String) : Api::SignedIn | Api::MfaNeeded | Nil
      sessions = SessionsService.new
      account = sessions.authenticate(user, password) || return
      return if password_closed?(account)

      id = account.id.not_nil!
      return Api::MfaNeeded.new(id, account.email) if @mfa.state(id).try(&.enabled)

      enrolling = @required.call.includes?(account.access)
      sessions.establish(account, enrolling)
      Api::SignedIn.new(account.email, account.access, enrolling)
    end

    def finish_mfa_sign_in(account_id : Int64) : Api::SignedIn?
      account = AccountRecord.find?(account_id)
      return unless account && account.active
      return if password_closed?(account)

      SessionsService.new.establish(account)
      Api::SignedIn.new(account.email, account.access)
    end

    # Single sign-on skips the local second step (the provider is responsible for one), unless the role must have a local
    # factor: then the session is limited to enrolling until the account has one, unless `JOOBQUI_MFA_SSO_EXEMPT` says the
    # provider's factor is enough. An account that already has a factor is let in as before: there is no code to ask for
    # in a redirect flow.
    def sign_in_sso(person : Api::Sso::Person, not_before : Int64? = nil) : Api::SignedIn
      account = AccountRecord.find?(person.id)
      raise Api::Forbidden.new("This account cannot sign in.", "sso_refused") unless account && account.active

      enrolling = !@sso_exempt && @required.call.includes?(account.access) && !(@mfa.state(person.id).try(&.enabled))
      SessionsService.new.establish(account, enrolling, not_before)
      Api::SignedIn.new(account.email, account.access, enrolling)
    end

    def password_matches?(account_id : Int64, password : String) : Bool
      AccountRecord.find?(account_id).try(&.authenticate(password)) || false
    end

    def mfa_enrolled(context : HTTP::Server::Context) : Nil
      JoobQUI.session.current_session.mfa_enrolling = false
    end

    private def password_closed?(account : AccountRecord) : Bool
      return false unless @sso_only && !account.access.admin?

      JoobQUI.log.info { "Password sign-in refused for account #{account.id}: single sign-on is the only way in for its role" }
      true
    end

    def sign_up(email : String, username : String, password : String, role : Api::Role = Api::Role::Viewer) : Nil
      AccountService.new.create(email, username, password, role)
    rescue ex : AccountService::Error
      raise Api::Invalid.new(ex.message.to_s)
    end

    def sign_up_unverified(email : String, username : String, password : String, role : Api::Role = Api::Role::Viewer) : Nil
      account = AccountService.new.create(email, username, password, role, verified: false)
      Api::Background.run("email verification") { AccountRecovery.new.send_verification(account) } # mailing is slow and not the caller's business
    rescue ex : AccountService::Error
      raise Api::Invalid.new(ex.message.to_s)
    end

    # Answers at once and does the work (the lookup, the token, the mail) afterwards, so a known and an unknown address
    # cost the caller the same time.
    def request_password_reset(email : String) : Nil
      Api::Background.run("password reset") { AccountRecovery.new.request_reset(email) }
    end

    def resend_verification(email : String) : Nil
      Api::Background.run("email verification resend") { AccountRecovery.new.resend_verification(email) }
    end

    def reset_password(token : String, password : String) : Nil
      AccountRecovery.new.reset_password(token, password)
    rescue AccountRecovery::SessionsNotEnded
      raise Api::SessionsNotEnded.new
    rescue ex : AccountService::Error
      raise Api::Invalid.new(ex.message.to_s)
    rescue AccountRecovery::InvalidToken
      raise Api::Invalid.new(AccountRecovery::INVALID_LINK)
    end

    def verify_email(token : String, password : String) : Nil
      AccountRecovery.new.verify_email(token, password)
    rescue AccountRecovery::WrongPassword
      raise Api::Invalid.new("That is not the password this account was created with. Use the password you chose when you signed up, or reset it.")
    rescue AccountRecovery::InvalidToken
      raise Api::Invalid.new(AccountRecovery::INVALID_LINK)
    end

    def sign_out(context : HTTP::Server::Context) : Nil
      JoobQUI.session.delete
      context.response.cookies.delete(JoobQUI.session.session_key)
      context.response.cookies.delete(JoobQUI.session.data_key)
    end
  end

  # Browsers use the signed-in session; scripts and the console's dev proxy use bearer tokens
  # (`JOOBQUI_API_TOKENS`: comma-separated SHA-256 hashes, e.g. `echo -n "$TOKEN" | sha256sum`; or tokens an admin
  # created in the console, kept in the database and checked after those).
  def self.api_authenticator : Api::Authenticator
    env_tokens = ENV["JOOBQUI_API_TOKENS"]?
    if plain = ENV["JOOBQUI_API_TOKEN"]?.try(&.strip.presence)
      role = ENV["JOOBQUI_API_TOKEN_ROLE"]?.try(&.strip.presence) || "admin"
      entry = "#{Api::BearerTokens.hash(plain)}:#{role}"
      env_tokens = env_tokens.try(&.presence) ? "#{env_tokens},#{entry}" : entry
    end
    Api::Authenticators.new([
      Api::BearerTokens.parse(env_tokens),
      Api::StoredTokens.new(TokenRepository.new, blocked: ->(owner : Int64) { MfaGate.owes?(owner) }, refused: ->(token : Api::ApiToken, reason : String) { token_refused(token, reason) }),
      Api::SessionCookie.new(-> { signed_in_principal }),
    ] of Api::Authenticator)
  end

  # A stored token that was turned away because its owner must enrol a second factor first, for the audit log (the reason is a
  # fixed word). The caller is not authenticated, so this is written without a principal.
  def self.token_refused(token : Api::ApiToken, reason : String) : Nil
    store = database_configured? ? AuditStore.new : RedisAuditStore.new
    store.record("attempt:token:#{Api.clean(token.name, 100)}", token.role, "", "token.refused", "token #{token.id}", reason, "denied")
  end

  # Whether this is a production deployment (`CRYSTAL_ENV=production`).
  def self.production? : Bool
    ENV["CRYSTAL_ENV"]? == "production"
  end

  # What cannot be made to work, said once at the start: tokens from the environment belong to no account, so a required
  # second factor cannot reach them; secrets sealed with a key that is not set; a development switch left on in production.
  def self.security_warnings(required : Array(Api::Role), sso : Api::Sso::Config?, exempt : Bool) : Nil
    unless required.empty?
      tokens = Api::BearerTokens.parse(ENV["JOOBQUI_API_TOKENS"]?)
      covered = tokens.roles.select { |role| required.includes?(role) }
      log.warn { "JOOBQUI_API_TOKENS holds tokens with the #{covered.map(&.wire).join(", ")} role, which must have a second factor: tokens from the environment belong to no account, so they work without one" } unless covered.empty?
      log.warn { "JOOBQUI_MFA_SSO_EXEMPT is on: single sign-on sessions of #{required.map(&.wire).join(", ")} do not have to enrol a second factor; the identity provider must enforce its own" } if exempt && sso
    end
    if sso && sso.allow_private? && production?
      log.error { "JOOBQUI_OIDC_ALLOW_PRIVATE_HOSTS is on in production: the identity provider may be plain http or on the internal network, and sign-in can be forged by anyone who can reach that network. Turn it off." }
    end
    if Api::Mfa::Service.production_without_key? && mfa_in_use?
      log.error { "Accounts have two-factor authentication on, but JOOBQUI_SECRETS_KEY is not set: their secrets were sealed with a key that may have changed, and people may be locked out. Set JOOBQUI_SECRETS_KEY to the key they were sealed with." }
    end
  end

  # Whether any account has a second factor on (false if the database cannot say; this is only for a warning).
  private def self.mfa_in_use? : Bool
    AccountRecord.where(mfa_enabled: true).exists?
  rescue
    false
  end

  # Who the session in front of this request is, or nil: signed out, expired, or not an account. The principal
  # remembers the session id and expiry, so a socket that outlives the request can ask later whether it still holds.
  def self.signed_in_principal : Api::Principal?
    current = session.current_session
    return unless current.valid? && current.authenticated?
    # A cookie carries the role it was issued with. If ending an account's sessions failed (Redis down) when it was
    # demoted or deactivated, the account's current state still wins, within `AccountStanding::TTL`.
    return unless AccountStanding.current?(current.user_id, current.role)

    name = current.email.presence || current.username.presence || return
    id, user, since, expires, role_name = current.session_id, current.user_id, current.signed_in_at, current.expires_at, current.role
    Api::Principal.new(name, cookie: true, role: Api::Role.from_wire?(current.role) || Api::Role::Viewer, account_id: user, enrolling: current.mfa_enrolling, alive: -> { Time.local < expires && !signed_out?(id, user, since) && AccountStanding.current?(user, role_name) })
  end

  # Whether the session was signed out. When Redis cannot say, assume not: a blip must not sign everyone out
  # (the next check will ask again).
  private def self.signed_out?(id : String, user : Int64?, since : Int64) : Bool
    SessionRevocations.revoked?(id, user, since)
  rescue ex : ::Redis::Error
    false
  end

  # How often the live stream checks that a connection's session still holds (`JOOBQUI_STREAM_PING_SECONDS`).
  private def self.stream_ping : Time::Span
    ENV["JOOBQUI_STREAM_PING_SECONDS"]?.try(&.to_i?).try { |seconds| seconds.clamp(1, 3600).seconds } || Api::Stream::Gate::PING_EVERY
  end

  # The mail an alert channel sends. A refusal becomes a `DeliveryFailed` so the dispatcher retries only what may work.
  def self.send_alert_email(to : String, subject : String, html : String) : Nil
    EmailService.new.deliver(to, subject, html)
  rescue ex : SmtpClient::Error
    raise Api::Notifications::DeliveryFailed.new(ex.message.to_s, retry: ex.retry?)
  end

  # Ends every session of the account; false when Redis could not record it (the sessions may then outlive the change).
  def self.end_sessions(account_id : Int64) : Bool
    SessionRevocations.revoke_all(account_id)
    true
  rescue ex : ::Redis::Error
    log.error { "Could not end the sessions of account #{account_id}: #{Api.clean(ex.message.to_s, 200)}" }
    false
  end

  # The second factor's service as the application runs it: an admin's reset goes through the common security reset
  # (sessions ended and the account's tokens revoked), and what is remembered about the factor is dropped when it changes.
  def self.mfa_service(store : Api::Mfa::Store, box : Api::Notifications::SecretBox) : Api::Mfa::Service
    Api::Mfa::Service.new(store, box, -> { JoobQ::RedisStore.instance.redis },
      end_sessions: ->(id : Int64) { SecurityReset.run(id).complete },
      changed: ->(id : Int64) { MfaGate.forget(id) })
  end

  # Single sign-on, when `JOOBQUI_OIDC_ISSUER` is set. A setting that cannot work stops the start with a message that names it.
  def self.sso_flow(config : Api::Sso::Config?, redis : ::Redis::PooledClient = JoobQ::RedisStore.instance.redis) : Api::Sso::Flow?
    unless config
      log.warn { "JOOBQUI_OIDC_ONLY is set but JOOBQUI_OIDC_ISSUER is not: password sign-in stays open" } if Api::Sso::Config.truthy?(ENV["JOOBQUI_OIDC_ONLY"]?, false)
      return
    end

    log.warn { "JOOBQUI_OIDC_ROLE_MAP is empty: every single sign-on attempt will be refused until it maps a group (or sets *=role)" } if config.role_map.empty?
    egress = Api::Notifications::Egress.new(allow_private: config.allow_private?)
    flow = Api::Sso::Flow.new(config, Api::Sso::Provider.new(config, egress), egress, SsoAccounts.new, -> { redis })
    flow
  end

  # `JOOBQUI_WORKFLOW_SCHEDULER`: true, 1, yes or on; false, 0, no or off; anything else is a typo, said once, and means off.
  def self.workflow_scheduler?(value : String? = ENV["JOOBQUI_WORKFLOW_SCHEDULER"]?) : Bool
    on = Api::Sso::Config.truthy?(value, false)
    known = {"true", "1", "yes", "on", "false", "0", "no", "off", ""}
    log.warn { "JOOBQUI_WORKFLOW_SCHEDULER=#{Api.clean(value.to_s, 40).inspect} is not true or false; workflow schedules are not fired by this process" } unless value.nil? || known.includes?(value.strip.downcase)
    on
  end

  # Whether this deployment runs on an eligible Enterprise licence (audit streaming), asked on each call so a licence
  # change applies without a restart. A process without a licence verifier has none.
  def self.enterprise_licence? : Bool
    return true if Licensing::Settings.dev_bypass?
    verifier = Licensing::DeploymentVerifier.current
    !verifier.nil? && verifier.eligible? && verifier.tier == "enterprise"
  end

  # The `/api/v1` server; `JOOBQUI_UI_DIR` (default `public/ui`) holds the built console.
  def self.api_server(authenticator : Api::Authenticator = api_authenticator, shared_saas_identity : Bool = false,
                      settings : ::JoobQUI::Settings::Admin? = nil, worker_join : Api::WorkerJoin::Setup? = nil) : Api::Server
    sso = Api::Sso::Config.from_env
    required = Api::Mfa::Service.required_from_env # a name that is no role stops the start
    store = PgMfaStore.new
    mfa = mfa_service(store, Api::Notifications::SecretBox.from_env)
    log.info { "Two-factor authentication is required for: #{required.map(&.wire).join(", ")}" } unless required.empty?
    exempt = Api::Sso::Config.truthy?(ENV["JOOBQUI_MFA_SSO_EXEMPT"]?, false)
    security_warnings(required, sso, exempt)
    audit_store = database_configured? ? AuditStore.new : RedisAuditStore.new
    channel_store = database_configured? ? PgChannelStore.new : RedisChannelStore.new
    Api::Server.new(authenticator, {"joobq" => JoobQ::VERSION, "joobq_pro" => JoobQPro::VERSION, "joobqui" => VERSION},
      AccountCredentials.new(store, sso.try(&.only?) || false, sso_exempt: exempt), ping_every: shared_saas_identity ? 5.seconds : stream_ping, sign_up: shared_saas_identity ? Api::SignUp::Closed : Api::SignUp.from_env, identity_info: shared_saas_identity ? Api::Sso::Info.new(true, "JoobQUI SaaS", true) : nil, audit: audit_store, tokens: TokenRepository.new, directory: AccountDirectory.new,
      audit_retention: AuditStore.retention, governance: AccountGovernance.new, retention: Api::Retention.settings, channels: channel_store, verify_email: AccountRecovery.verification_required?,
      mailer: ->(to : String, subject : String, html : String) { JoobQUI.send_alert_email(to, subject, html) },
      mfa: mfa, sso: sso_flow(sso), workflow_attributes: Api::DeclaredAttributes.from_env,
      workflow_scheduler: workflow_scheduler?, archive: Api::WorkflowArchive.from_env, settings: settings,
      worker_join: worker_join, enterprise: -> { enterprise_licence? })
      .register(Workflows.smoke_test)
      .register(Workflows.frontend_e2e)
  end
end
