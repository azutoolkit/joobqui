require "../api/background"

module JoobQUI::ControlPlane
  class IdentityRecovery
    @mailer : JoobQUI::SmtpClient?
    @support : String
    @postal : String?
    getter signup : Bool

    # `mailer` replaces the SMTP client built from `SMTP_*` (specs pass one that records what it was asked to send).
    def initialize(@db : DB::Database, @identity : Identity::Runtime, @limits : RateLimiter, env = ENV, mailer : JoobQUI::SmtpClient? = nil)
      @signup = env["JOOBQUI_SIGNUP_POLICY"]? == "open"
      raise ArgumentError.new("JOOBQUI_SIGNUP_POLICY must be closed or open") unless %w[closed open].includes?(env["JOOBQUI_SIGNUP_POLICY"]? || "closed")
      # The sender is also the address the mails name for support.
      @support = env["SMTP_FROM"]?.try(&.strip.presence) || JoobQUI::ControlPlane::RecoveryMail::SUPPORT
      @postal = RecoveryMail.postal_address(env)
      if mailer
        @mailer = mailer
      elsif host = env["SMTP_HOST"]?.presence
        @mailer = JoobQUI::SmtpClient.new(host, (env["SMTP_PORT"]? || "587").to_i, Identity::Settings.secret(env, "SMTP_USERNAME"), Identity::Settings.secret(env, "SMTP_PASSWORD"), @support, "JoobQ")
      end
      raise ArgumentError.new("Open signup requires SMTP") if @signup && !@mailer
    end

    def enabled? : Bool
      !@mailer.nil?
    end

    def call(context : HTTP::Server::Context) : JsonResponse
      raise ApiFailure.new(405, "method_not_allowed") unless context.request.method == "POST"
      raise ApiFailure.new(403, "csrf_required") unless context.request.headers["X-Requested-With"]? == "joobqui"
      raise ApiFailure.new(415, "unsupported_media_type") unless context.request.headers["Content-Type"]?.to_s.split(';').first == "application/json"
      raise ApiFailure.new(503, "recovery_unavailable") unless enabled?
      peer = ClientAddress.of(context)
      raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("recovery:peer:#{Digest::SHA256.hexdigest(peer)}", 20, 900)
      text = IO::Memory.new
      context.request.body.try { |io| IO.copy(io, text, 4097) }
      raise ApiFailure.new(413, "request_too_large") if text.size > 4096
      body = JSON.parse(text.to_s)
      case context.request.path
      when "/auth/accounts"
        raise ApiFailure.new(403, "signup_closed") unless @signup
        email = body["email"].as_s.strip.downcase
        password = body["password"].as_s
        valid_email!(email)
        valid_password!(password)
        username = body["username"].as_s
        raise ApiFailure.new(422, "invalid_username") unless (3..100).includes?(username.bytesize)
        # Signing up creates no tenant authority. An explicit invitation is
        # required before this account can access any organization's data.
        @db.exec("INSERT INTO accounts(email,username,password_hash,active,email_verified) VALUES($1,$2,$3,true,false) ON CONFLICT(email) DO NOTHING", email, username, Crypto::Bcrypt::Password.create(password).to_s)
        request_link(email, "verify")
      when "/auth/password/forgot", "/auth/email/resend"
        request_link(body["email"].as_s.strip.downcase, context.request.path.ends_with?("forgot") ? "reset" : "verify")
      when "/auth/password/reset", "/reset"
        reset(body["token"].as_s, body["password"].as_s)
      when "/auth/email/verify", "/verify"
        verify(body["token"].as_s, body["password"].as_s)
      else
        raise ApiFailure.new(404, "not_found")
      end
      JsonResponse.empty
    rescue JSON::ParseException | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_recovery_request")
    end

    # Mails a single-use link (`verify` or `reset`) when the account is eligible; silent otherwise, so the answer
    # never tells whether an address has an account. Used by recovery and by the portal's sign-up.
    def request_link(email : String, purpose : String) : Nil
      valid_email!(email)
      return unless @limits.allow?("recovery:email:#{Digest::SHA256.hexdigest(email)}", 3, 900)
      acc = Records::Account.on(@db).where(active: true).where { CQL.raw("lower(email) = ?", email) }.first || return
      # A reset link also reaches unverified accounts: following it proves the inbox, so `reset` verifies the email too.
      return if purpose == "verify" && acc.email_verified
      token = Random::Secure.hex(32)
      payload = {purpose: purpose, account_id: acc.id!, email: email, fingerprint: Digest::SHA256.hexdigest(acc.password_hash)}
      Records::AuthlyState.insert(@db).values(key_hash: Digest::SHA256.hexdigest(token), payload: JSON.parse(payload.to_json), expires_at: Time.utc + (purpose == "reset" ? 30.minutes : 24.hours)).commit
      # The fragment is not sent to the server or in Referer headers.
      link = "#{@identity.settings.issuer}/ui/?recovery=#{purpose}#token=#{token}"
      deliver(email, RecoveryMail.render(purpose, link, email, @support, @postal))
    end

    # Tells the owner of an existing account that someone signed up with its address. Silent for an address with no
    # active account, and held to one mail an hour, a cap of its own so it cannot use up the allowance of the links.
    def notify_exists(email : String) : Nil
      return unless @limits.allow?("recovery:exists:#{Digest::SHA256.hexdigest(email)}", 1, 3600)
      Records::Account.on(@db).where(active: true).where { CQL.raw("lower(email) = ?", email) }.first || return
      deliver(email, RecoveryMail.render("exists", "#{@identity.settings.issuer}/ui/", email, @support, @postal))
    end

    # Mail goes out after the answer, so a caller cannot tell an address that has an account by how long the answer takes.
    private def deliver(email : String, mail : RecoveryMail::Message) : Nil
      mailer = @mailer.not_nil!
      Api::Background.run("recovery mail") do
        JoobQUI::SmtpClient.retrying { mailer.deliver(email, mail.subject, mail.html, mail.text) }
      rescue JoobQUI::SmtpClient::Error
        # No addresses or tokens in logs.
        Log.warn { "identity_recovery_delivery_failed" }
      end
    end

    def reset(token : String, password : String) : Nil
      valid_password!(password)
      complete(token, "reset") do |c, state|
        # The link was mailed to this address, so using it verifies the address as well.
        changed = c.exec("UPDATE accounts SET password_hash=$2, email_verified=true WHERE id=$1 AND active=true AND lower(email)=$3 AND encode(sha256(convert_to(password_hash,'UTF8')),'hex')=$4", state["account_id"].as_i64, Crypto::Bcrypt::Password.create(password).to_s, state["email"].as_s, state["fingerprint"].as_s)
        raise ApiFailure.new(422, "invalid_recovery_token") unless changed.rows_affected == 1
        # Account trigger revokes both generations, children and pending challenges.
      end
    end

    # The link only completes with the password the account was made with. An address someone else signed up with has a
    # password its owner does not know, so following the mailed link hands that person nothing; a wrong password
    # leaves the link usable (the transaction rolls back), and a forgotten one is replaced through `reset`, which also
    # verifies the address.
    def verify(token : String, password : String) : Nil
      complete(token, "verify") do |c, state|
        hash = c.query_one?("SELECT password_hash FROM accounts WHERE id=$1 AND active=true", state["account_id"].as_i64, as: String)
        raise ApiFailure.new(422, "invalid_recovery_token") unless hash
        raise ApiFailure.new(422, "verification_password_invalid") unless password_matches?(hash, password)
        changed = Records::Account.update(c).set(email_verified: true).where(id: state["account_id"].as_i64, active: true, email_verified: false).where { CQL.raw("lower(email) = ?", state["email"].as_s) }.commit
        raise ApiFailure.new(422, "invalid_recovery_token") unless changed.rows_affected == 1
      end
    end

    private def password_matches?(hash : String, password : String) : Bool
      Crypto::Bcrypt::Password.new(hash).verify(password)
    rescue
      false
    end

    private def complete(token : String, purpose : String, &) : Nil
      raise ApiFailure.new(422, "invalid_recovery_token") unless /\A[0-9a-f]{64}\z/.matches?(token)
      @db.transaction do |tx|
        c = tx.connection
        text = c.query_one?("DELETE FROM authly_states WHERE key_hash=$1 AND expires_at>now() AND payload->>'purpose'=$2 RETURNING payload::text", Digest::SHA256.hexdigest(token), purpose, as: String) || raise ApiFailure.new(422, "invalid_recovery_token")
        state = JSON.parse(text)
        yield c, state
        c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) SELECT organization_id,$2,$3,'success' FROM organization_memberships WHERE account_id=$1", state["account_id"].as_i64, "account:#{state["account_id"].as_i64}", "account.#{purpose}")
      end
    end

    private def valid_email!(email)
      IdentityRecovery.valid_email!(email)
    end

    private def valid_password!(password)
      IdentityRecovery.valid_password!(password)
    end

    def self.valid_email!(email : String) : Nil
      raise ApiFailure.new(422, "invalid_email") unless email.bytesize <= 254 && /\A[^@\s]+@[^@\s]+\z/.matches?(email)
    end

    # The one password rule of the portal (sign-up, reset): 12 to 72 bytes (bcrypt reads no further).
    def self.valid_password!(password : String) : Nil
      raise ApiFailure.new(422, "invalid_password") unless (12..72).includes?(password.bytesize)
    end
  end
end
