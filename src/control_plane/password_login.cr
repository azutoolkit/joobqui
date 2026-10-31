require "crypto/bcrypt/password"
require "./browser_sessions"
require "./console"

module JoobQUI::ControlPlane
  # First-party SaaS sign-in. Self-hosted passwords never pass through this API.
  class PasswordLogin
    DUMMY = Crypto::Bcrypt::Password.create("dummy-account-never-authenticated").to_s

    def initialize(@db : DB::Database, @limiter : RateLimiter, @directory : ConsoleDirectory, @sessions : BrowserSessions); end

    def call(email : String, password : String, organization : String?, peer : String) : {String, String}
      email = email.strip.downcase
      raise ApiFailure.new(401, "invalid_credentials") unless (1..254).includes?(email.bytesize) && (1..72).includes?(password.bytesize)
      raise ApiFailure.new(429, "rate_limited") unless @limiter.allow?("login:peer:#{Digest::SHA256.hexdigest(peer)}", 300, 300) && @limiter.allow?("login:email:#{Digest::SHA256.hexdigest(email)}", 5, 300)
      row = @db.query_one?("SELECT id,password_hash,active,mfa_enabled,email_verified FROM accounts WHERE lower(email)=$1", email, as: {Int64, String, Bool, Bool, Bool})
      hash = row ? row[1] : DUMMY
      verified = begin
        Crypto::Bcrypt::Password.new(hash).verify(password)
      rescue
        Crypto::Bcrypt::Password.new(DUMMY).verify(password)
        false
      end
      raise ApiFailure.new(401, "invalid_credentials") unless row && verified && row[2] && !row[3] && row[4]
      account = row[0]
      org = organization.presence.try { |id| UUID.new(id) }
      membership = if org
                     @db.query_one?("SELECT organization_id,role FROM organization_memberships WHERE account_id=$1 AND organization_id=$2", account, org, as: {UUID, String})
                   else
                     @db.query_one?("SELECT organization_id,role FROM organization_memberships WHERE account_id=$1 ORDER BY organization_id LIMIT 1", account, as: {UUID, String})
                   end
      raise ApiFailure.new(401, "invalid_credentials") unless membership
      principal = Principal.new(membership[0], account, JoobQPro::Tenancy::Role.parse(membership[1]), organization_locked: false)
      source = PostgresSessions.new(@db).issue(account)
      browser = @sessions.issue(principal, source)
      {browser, @directory.organizations(principal)}
    rescue ArgumentError
      raise ApiFailure.new(401, "invalid_credentials")
    end
  end

  class PasswordLoginEndpoint
    include Azu::Routable

    def initialize(@service : PasswordLogin); end

    def call(context : HTTP::Server::Context)
      raise ApiFailure.new(403, "csrf_required") unless context.request.headers["X-Requested-With"]? == "joobqui"
      raise ApiFailure.new(415, "unsupported_media_type") unless context.request.headers["Content-Type"]?.to_s.split(';')[0] == "application/json"
      text = IO::Memory.new
      context.request.body.try { |io| IO.copy(io, text, 4097) }
      raise ApiFailure.new(413, "request_too_large") if text.size > 4096
      body = JSON.parse(text.to_s)
      raise ApiFailure.new(422, "invalid_login_request") unless (body.as_h.keys - %w[email password organization_id]).empty?
      peer = context.request.remote_address.as?(Socket::IPAddress).try(&.address) || "unknown"
      cookie, response = @service.call(body["email"].as_s, body["password"].as_s, body["organization_id"]?.try(&.as_s), peer)
      context.response.cookies << HTTP::Cookie.new("joobqui.control_session", cookie, path: "/", secure: true, http_only: true, samesite: HTTP::Cookie::SameSite::Strict, max_age: 1.hour)
      context.response.headers["Cache-Control"] = "no-store"
      context.response.content_type = "application/json"
      context.response << response
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_login_request")
    end
  end
end
