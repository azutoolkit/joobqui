require "../api"
require "../workflows/smoke_test"

module JoobQUI
  # Signing in through the existing account system, so API sessions are ordinary app sessions.
  class AccountCredentials < Api::Credentials
    def sign_in(user : String, password : String) : Api::SignedIn?
      return unless SessionsService.new.create(user, password)

      current = JoobQUI.session.current_session
      name = current.email.presence || current.username.presence || return
      Api::SignedIn.new(name, Api::Role.from_wire?(current.role) || Api::Role::Viewer)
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

    def verify_email(token : String) : Nil
      AccountRecovery.new.verify_email(token)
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
    Api::Authenticators.new([
      Api::BearerTokens.parse(ENV["JOOBQUI_API_TOKENS"]?),
      Api::StoredTokens.new(TokenRepository.new),
      Api::SessionCookie.new(-> { signed_in_principal }),
    ] of Api::Authenticator)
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
    Api::Principal.new(name, cookie: true, role: Api::Role.from_wire?(current.role) || Api::Role::Viewer, account_id: user, alive: -> { Time.local < expires && !signed_out?(id, user, since) && AccountStanding.current?(user, role_name) })
  end

  # Whether the session was signed out. When Redis cannot say, assume not: a blip must not sign everyone out
  # (the next check will ask again).
  private def self.signed_out?(id : String, user : Int64?, since : Int64) : Bool
    SessionRevocations.revoked?(id, user, since)
  rescue ex : Redis::Error
    false
  end

  # How often the live stream checks that a connection's session still holds (`JOOBQUI_STREAM_PING_SECONDS`).
  private def self.stream_ping : Time::Span
    ENV["JOOBQUI_STREAM_PING_SECONDS"]?.try(&.to_i?).try { |seconds| seconds.clamp(1, 3600).seconds } || Api::Stream::Upgrader::PING_EVERY
  end

  # The mail an alert channel sends. A refusal becomes a `DeliveryFailed` so the dispatcher retries only what may work.
  def self.send_alert_email(to : String, subject : String, html : String) : Nil
    EmailService.new.deliver(to, subject, html)
  rescue ex : SmtpClient::Error
    raise Api::Notifications::DeliveryFailed.new(ex.message.to_s, retry: ex.retry?)
  end

  # The `/api/v1` server; `JOOBQUI_UI_DIR` (default `public/ui`) holds the built console.
  def self.api_server : Api::Server
    Api::Server.new(api_authenticator, {"joobq" => JoobQ::VERSION, "joobq_pro" => JoobQPro::VERSION, "joobqui" => VERSION},
      AccountCredentials.new, ping_every: stream_ping, audit: AuditStore.new, tokens: TokenRepository.new, directory: AccountDirectory.new,
      audit_retention: AuditStore.retention, governance: AccountGovernance.new, retention: Api::Retention.settings, channels: PgChannelStore.new, verify_email: AccountRecovery.verification_required?,
      mailer: ->(to : String, subject : String, html : String) { JoobQUI.send_alert_email(to, subject, html) }).register(Workflows.smoke_test)
  end
end
