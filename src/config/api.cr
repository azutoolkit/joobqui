require "../api"
require "../workflows/smoke_test"

module JoobQUI
  # Signing in through the existing account system, so API sessions are ordinary app sessions.
  class AccountCredentials < Api::Credentials
    def sign_in(user : String, password : String) : String?
      return unless SessionsService.new.create(user, password)

      current = JoobQUI.session.current_session
      current.email.presence || current.username.presence
    end

    def sign_out(context : HTTP::Server::Context) : Nil
      JoobQUI.session.delete
      context.response.cookies.delete(JoobQUI.session.session_key)
      context.response.cookies.delete(JoobQUI.session.data_key)
    end
  end

  # Browsers use the signed-in session; scripts and the console's dev proxy use bearer tokens
  # (`JOOBQUI_API_TOKENS`: comma-separated SHA-256 hashes, e.g. `echo -n "$TOKEN" | sha256sum`).
  def self.api_authenticator : Api::Authenticator
    Api::Authenticators.new([
      Api::BearerTokens.parse(ENV["JOOBQUI_API_TOKENS"]?),
      Api::SessionCookie.new(-> { signed_in_principal }),
    ] of Api::Authenticator)
  end

  # Who the session in front of this request is, or nil: signed out, expired, or not an account. The principal
  # remembers the session id and expiry, so a socket that outlives the request can ask later whether it still holds.
  def self.signed_in_principal : Api::Principal?
    current = session.current_session
    return unless current.valid? && current.authenticated?

    name = current.email.presence || current.username.presence || return
    id, expires = current.session_id, current.expires_at
    Api::Principal.new(name, cookie: true, alive: -> { Time.local < expires && !SessionRevocations.revoked?(id) })
  end

  # The `/api/v1` server; `JOOBQUI_UI_DIR` (default `public/ui`) holds the built console.
  def self.api_server : Api::Server
    Api::Server.new(api_authenticator, {"joobq" => JoobQ::VERSION, "joobq_pro" => JoobQPro::VERSION, "joobqui" => VERSION},
      AccountCredentials.new).register(Workflows.smoke_test)
  end
end
