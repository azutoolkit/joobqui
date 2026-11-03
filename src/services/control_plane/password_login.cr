require "crypto/bcrypt/password"
require "./browser_sessions"
require "./console"
require "./identity_mfa"

module JoobQUI::ControlPlane
  # First-party SaaS sign-in. Self-hosted passwords never pass through this API.
  class PasswordLogin
    DUMMY = Crypto::Bcrypt::Password.create("dummy-account-never-authenticated").to_s

    def initialize(@db : DB::Database, @limiter : RateLimiter, @directory : ConsoleDirectory, @sessions : BrowserSessions, @mfa : IdentityMfa? = nil); end

    def call(email : String, password : String, organization : String?, peer : String) : {String, String}
      email = email.strip.downcase
      raise ApiFailure.new(401, "invalid_credentials") unless (1..254).includes?(email.bytesize) && (1..72).includes?(password.bytesize)
      raise ApiFailure.new(429, "rate_limited") unless @limiter.allow?("login:peer:#{Digest::SHA256.hexdigest(peer)}", 300, 300) && @limiter.allow?("login:email:#{Digest::SHA256.hexdigest(email)}", 5, 300)
      row = Records::Account.on(@db).where { CQL.raw("lower(email) = ?", email) }.first
      hash = row ? row.password_hash : DUMMY
      verified = begin
        Crypto::Bcrypt::Password.new(hash).verify(password)
      rescue
        Crypto::Bcrypt::Password.new(DUMMY).verify(password)
        false
      end
      raise ApiFailure.new(401, "invalid_credentials") unless row && verified && row.active && row.email_verified
      account = row.id!
      if row.mfa_enabled
        service = @mfa || raise ApiFailure.new(401, "invalid_credentials")
        challenge = service.challenge(account, organization)
        raise ApiFailure.new(401, "mfa_required", JSON.parse({challenge: challenge, expires_in: 300}.to_json))
      end
      finish(account, organization)
    end

    def finish(account : Int64, organization : String?, mfa_verified : Bool = false) : {String, String}
      raise ApiFailure.new(401, "invalid_credentials") unless @db.query_one?("SELECT true FROM accounts WHERE id=$1 AND active=true AND email_verified=true", account, as: Bool)
      org = organization.presence.try { |id| UUID.new(id) }
      membership = if org
                     @db.query_one?("SELECT organization_id,role FROM organization_memberships WHERE account_id=$1 AND organization_id=$2", account, org, as: {UUID, String})
                   else
                     @db.query_one?("SELECT organization_id,role FROM organization_memberships WHERE account_id=$1 ORDER BY organization_id LIMIT 1", account, as: {UUID, String})
                   end
      raise ApiFailure.new(401, "invalid_credentials") unless membership
      principal = Principal.new(membership[0], account, JoobQPro::Tenancy::Role.parse(membership[1]), organization_locked: false, mfa_enrolling: !@mfa.nil? && IdentityMfa.required?(@db, account) && @db.query_one("SELECT NOT mfa_enabled FROM accounts WHERE id=$1", account, as: Bool), mfa_verified: mfa_verified)
      source = PostgresSessions.new(@db).issue(account)
      browser = @sessions.issue(principal, source)
      {browser, @directory.organizations(principal)}
    rescue ArgumentError
      raise ApiFailure.new(401, "invalid_credentials")
    end
  end
end

require "../../endpoints/control_plane/identity_endpoints"
