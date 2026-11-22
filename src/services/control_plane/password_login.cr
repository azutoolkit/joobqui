module JoobQUI::ControlPlane
  # First-party SaaS sign-in. Self-hosted passwords never pass through this API.
  class PasswordLogin
    DUMMY                     = Crypto::Bcrypt::Password.create("dummy-account-never-authenticated").to_s
    ACCOUNT_PROVISIONING_LOCK = 7_426_121_001_i64
    TERMS_REQUIRED            = JSON.parse(%({"message":"Accept the Terms of Service and the Privacy Policy to create an account."}))

    # Sign-up is open only with `JOOBQUI_SIGNUP_POLICY=open`, which `recovery` reads (it also mails the verification
    # link). Without Authly there is no `IdentityRecovery`, so sign-up is closed.
    def initialize(@db : DB::Database, @limiter : RateLimiter, @directory : ConsoleDirectory, @sessions : BrowserSessions, @mfa : IdentityMfa? = nil, @recovery : IdentityRecovery? = nil); end

    def signup_open? : Bool
      @recovery.try(&.signup) || false
    end

    def call(email : String, password : String, organization : String?, peer : String) : {String, String}
      email = email.strip.downcase
      raise ApiFailure.new(401, "invalid_credentials") unless (1..254).includes?(email.bytesize) && (1..72).includes?(password.bytesize)
      raise ApiFailure.new(429, "rate_limited") unless allowed?(email, peer)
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
        challenge = service.challenge(account, organization, locked: false)
        raise ApiFailure.new(401, "mfa_required", JSON.parse({challenge: challenge, expires_in: 300}.to_json))
      end
      finish(account, organization, locked: false)
    end

    # A caller may try an address 5 times in 5 minutes. The count is per caller (an IPv6 caller is its /64 network, which
    # one subscriber controls whole) and address, so a stranger who guesses at an address locks out only their own network;
    # the limit on the address as a whole is higher and caps what many callers together can guess: 20 tries in 5 minutes,
    # about 5,700 a day. The worst case: a stranger with five networks uses that up and the owner waits out the window.
    private def allowed?(email : String, peer : String) : Bool
      @limiter.allow?("login:peer:#{Digest::SHA256.hexdigest(peer)}", 300, 300) &&
        @limiter.allow?("login:pair:#{Digest::SHA256.hexdigest("#{PasswordLogin.network(peer)}|#{email}")}", 5, 300) &&
        @limiter.allow?("login:email:#{Digest::SHA256.hexdigest(email)}", 20, 300)
    end

    # The caller's network: an IPv4 address as it is, an IPv6 one cut to its first 64 bits.
    def self.network(peer : String) : String
      return peer unless peer.includes?(':')
      halves = peer.split("::", 2)
      left = halves[0].split(':').reject(&.empty?)
      right = halves.size == 2 ? halves[1].split(':').reject(&.empty?) : [] of String
      groups = left + Array.new({8 - left.size - right.size, 0}.max, "0") + right
      return peer unless groups.size == 8 && groups.all? { |group| group.to_i?(16) }
      groups[0, 4].map { |group| group.to_i(16).to_s(16) }.join(':') + "::/64"
    end

    def signup(
      email : String,
      username : String,
      password : String,
      organization_name : String,
      organization_slug : String?,
      peer : String,
      *,
      accept_terms : Bool,
    ) : Nil
      recovery = @recovery
      raise ApiFailure.new(403, "sign_up_closed") unless recovery && recovery.signup
      raise ApiFailure.new(422, "terms_not_accepted", TERMS_REQUIRED) unless accept_terms
      email = email.strip.downcase
      username = username.strip
      org_name = organization_name.strip

      IdentityRecovery.valid_email!(email)
      IdentityRecovery.valid_password!(password)
      raise ApiFailure.new(422, "invalid_signup_request") unless (3..100).includes?(username.bytesize)
      raise ApiFailure.new(422, "invalid_signup_request") unless (1..200).includes?(org_name.bytesize)

      raise ApiFailure.new(429, "rate_limited") unless @limiter.allow?("signup:peer:#{Digest::SHA256.hexdigest(peer)}", 10, 600) &&
                                                       @limiter.allow?("signup:email:#{Digest::SHA256.hexdigest(email)}", 3, 600)

      slug = if s = organization_slug.presence
               s.strip.downcase
             else
               raw = org_name.downcase.gsub(/[^a-z0-9]+/, "-").strip("-")
               raw.empty? ? "org-#{Random::Secure.hex(4)}" : (raw.size > 50 ? raw[0..49] : raw)
             end
      raise ApiFailure.new(422, "invalid_slug") unless /\A[a-z0-9][a-z0-9-]{0,62}\z/.matches?(slug)

      account_id = 0_i64
      org_id = UUID.empty
      # Hashed before the address is looked up, so an address with an account takes as long as a new one.
      password_hash = Crypto::Bcrypt::Password.create(password).to_s
      registered = false

      @db.transaction do |tx|
        c = tx.connection
        c.exec("SELECT pg_advisory_xact_lock($1)", ACCOUNT_PROVISIONING_LOCK)

        if c.query_one?("SELECT id FROM accounts WHERE email=$1", email, as: Int64)
          registered = true
          next
        end

        if c.query_one?("SELECT id FROM organizations WHERE slug=$1", slug, as: UUID)
          slug = "#{slug[0..45]}-#{Random::Secure.hex(3)}"
        end

        # Unverified until the mailed link is followed: login (`call`, `finish`) refuses it until then. No billing
        # row: the organization has no licence until Checkout (or a platform grant) gives it one.
        account_id = c.query_one(
          "INSERT INTO accounts(email, username, password_hash, active, email_verified, role, platform_admin) VALUES ($1, $2, $3, true, false, 'admin', false) RETURNING id",
          email, username, password_hash, as: Int64
        )

        org_id = UUID.random
        c.exec("INSERT INTO organizations(id, slug, name) VALUES ($1, $2, $3)", org_id, slug, org_name)
        c.exec("INSERT INTO organization_memberships(organization_id, account_id, role, role_locked) VALUES ($1, $2, 'admin', true)", org_id, account_id)

        c.exec("INSERT INTO control_audit(organization_id, actor, action, outcome) VALUES ($1, $2, 'account.signup', 'success')", org_id, "account:#{account_id}")
        TermsAcceptances.record(c, org_id, "signup", account_id: account_id, email: email)
      end

      # The answer is the same for an address that has an account: its owner is told by mail, the caller is not.
      registered ? recovery.notify_exists(email) : recovery.request_link(email, "verify")
    end

    # *locked* ties the session to the organization it opens in; *environment* keeps a session's environment scope.
    def finish(account : Int64, organization : String?, mfa_verified : Bool = false, *, locked : Bool, environment : UUID? = nil) : {String, String}
      raise ApiFailure.new(401, "invalid_credentials") unless @db.query_one?("SELECT true FROM accounts WHERE id=$1 AND active=true AND email_verified=true", account, as: Bool)
      org = organization.presence.try { |id| UUID.new(id) }
      membership = if org
                     @db.query_one?("SELECT organization_id,role FROM organization_memberships WHERE account_id=$1 AND organization_id=$2", account, org, as: {UUID, String})
                   else
                     @db.query_one?("SELECT organization_id,role FROM organization_memberships WHERE account_id=$1 ORDER BY organization_id LIMIT 1", account, as: {UUID, String})
                   end
      raise ApiFailure.new(401, "invalid_credentials") unless membership
      principal = Principal.new(membership[0], account, JoobQPro::Tenancy::Role.parse(membership[1]), (environment if locked), organization_locked: false, mfa_enrolling: !@mfa.nil? && IdentityMfa.required?(@db, account) && @db.query_one("SELECT NOT mfa_enabled FROM accounts WHERE id=$1", account, as: Bool), mfa_verified: mfa_verified)
      source = PostgresSessions.new(@db).issue(account)
      browser = @sessions.issue(principal, source, locked ? membership[0] : nil)
      {browser, @directory.organizations(principal)}
    rescue ArgumentError
      raise ApiFailure.new(401, "invalid_credentials")
    end
  end
end
