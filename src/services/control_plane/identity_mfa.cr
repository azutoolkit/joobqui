module JoobQUI::ControlPlane
  class IdentityMfa
    # What a completed challenge hands to `PasswordLogin#finish`: *locked* is the sign-in's own organization lock.
    record Completed, account : Int64, organization : String?, locked : Bool

    def initialize(@db : DB::Database, @limits : RateLimiter, @box : Api::Notifications::SecretBox); end

    def self.required?(db : DB::Database, account : Int64) : Bool
      Identity::Runtime.mfa_required?(db, account)
    end

    # *locked*: an SSO sign-in is locked to the organization whose provider vouched for it, a password one is not.
    def challenge(account : Int64, organization : String?, *, locked : Bool) : String
      token = Random::Secure.hex(32)
      @db.exec("INSERT INTO authly_states(key_hash,payload,expires_at) VALUES($1,$2::jsonb,now()+interval '5 minutes')", Digest::SHA256.hexdigest(token), {purpose: "mfa", account_id: account, organization_id: organization, locked: locked}.to_json)
      token
    end

    def complete(challenge : String, code : String, peer : String) : Completed
      raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("mfa:peer:#{Digest::SHA256.hexdigest(peer)}", 30, 300)
      raise ApiFailure.new(401, "mfa_challenge_invalid") unless /\A[0-9a-f]{64}\z/.matches?(challenge)
      hash = Digest::SHA256.hexdigest(challenge)
      text = @db.query_one?("UPDATE authly_states SET attempts=attempts+1 WHERE key_hash=$1 AND expires_at>now() AND attempts<5 AND payload->>'purpose'='mfa' RETURNING payload::text", hash, as: String) || raise ApiFailure.new(401, "mfa_challenge_invalid")
      state = JSON.parse(text)
      account = state["account_id"].as_i64
      verify(account, code)
      raise ApiFailure.new(401, "mfa_challenge_invalid") unless @db.exec("DELETE FROM authly_states WHERE key_hash=$1 AND expires_at>now()", hash).rows_affected == 1
      # A challenge stored before `locked` existed is taken as locked, the stricter case.
      Completed.new(account, state["organization_id"]?.try(&.as_s?), state["locked"]?.try(&.as_bool?) != false)
    end

    def status(account : Int64) : String
      row = Records::AuthlyFactor.on(@db).where(account_id: account).first.try(&.enabled)
      codes = Records::AuthlyRecoveryCode.on(@db).where(account_id: account).count
      {enabled: row == true, recovery_codes: codes, required: IdentityMfa.required?(@db, account), pending_setup: row == false}.to_json
    end

    def setup(account : Int64) : String
      secret = Api::Mfa::Totp.generate_secret
      sealed = @box.seal(secret, "mfa:#{account}")
      changed = @db.exec("INSERT INTO authly_factors(account_id,secret) VALUES($1,$2) ON CONFLICT(account_id) DO UPDATE SET secret=EXCLUDED.secret WHERE authly_factors.enabled=false", account, sealed).rows_affected
      raise ApiFailure.new(409, "mfa_already_enabled") unless changed == 1
      email = Records::Account.on(@db).where(id: account).first!.email
      {secret: secret, uri: Api::Mfa::Totp.uri("JoobQ Console", email, secret)}.to_json
    end

    def enable(account : Int64, code : String) : String
      guard(account)
      codes = recovery_codes
      @db.transaction do |tx|
        c = tx.connection
        sealed = c.query_one?("SELECT secret FROM authly_factors WHERE account_id=$1 AND enabled=false FOR UPDATE", account, as: String) || raise ApiFailure.new(409, "mfa_setup_required")
        step = Api::Mfa::Totp.match(@box.open(sealed, "mfa:#{account}"), code, Time.utc) || raise ApiFailure.new(401, "mfa_code_invalid")
        Records::AuthlyFactor.update(c).set(enabled: true, last_step: step).where(account_id: account).commit
        Records::Account.update(c).set(mfa_enabled: true).where(id: account).commit
        replace_codes(c, account, codes)
        audit(c, account, "mfa.enable")
      end
      {recovery_codes: codes}.to_json
    end

    def verify(account : Int64, code : String) : Nil
      guard(account)
      sealed = Records::AuthlyFactor.on(@db).where(account_id: account, enabled: true).first.try(&.secret) || raise ApiFailure.new(503, "mfa_secret_unavailable")
      if /\A[0-9]{6}\z/.matches?(code)
        step = Api::Mfa::Totp.match(@box.open(sealed, "mfa:#{account}"), code, Time.utc)
        return if step && @db.exec("UPDATE authly_factors SET last_step=$2 WHERE account_id=$1 AND enabled=true AND (last_step IS NULL OR last_step<$2)", account, step).rows_affected == 1
      elsif code.bytesize <= 100
        return if Records::AuthlyRecoveryCode.delete(@db).where(account_id: account, code_hash: recovery_hash(account, code)).commit.rows_affected == 1
      end
      raise ApiFailure.new(401, "mfa_code_invalid")
    rescue Api::Notifications::SecretBox::Unreadable
      raise ApiFailure.new(503, "mfa_secret_unavailable")
    end

    def regenerate(account : Int64, code : String) : String
      verify(account, code)
      codes = recovery_codes
      @db.transaction do |tx|
        c = tx.connection
        raise ApiFailure.new(409, "mfa_disabled") unless c.query_one?("SELECT true FROM authly_factors WHERE account_id=$1 AND enabled=true FOR UPDATE", account, as: Bool)
        replace_codes(c, account, codes)
        audit(c, account, "mfa.recovery_codes")
      end
      {recovery_codes: codes}.to_json
    end

    def disable(account : Int64, password : String, code : String) : Nil
      raise ApiFailure.new(403, "mfa_required_for_role") if IdentityMfa.required?(@db, account)
      hash = Records::Account.on(@db).where(id: account, active: true).first!.password_hash
      raise ApiFailure.new(401, "invalid_credentials") unless Crypto::Bcrypt::Password.new(hash).verify(password)
      verify(account, code)
      @db.transaction do |tx|
        c = tx.connection
        Records::AuthlyFactor.delete(c).where(account_id: account).commit
        Records::AuthlyRecoveryCode.delete(c).where(account_id: account).commit
        Records::Account.update(c).set(mfa_enabled: false).where(id: account).commit
        revoke(c, account)
        audit(c, account, "mfa.disable")
      end
    end

    def revoke(c : DB::Connection, account : Int64) : Nil
      now = Records.database_time(c)
      Records::ControlSession.update(c).set(revoked_at: now).where(account_id: account, revoked_at: nil).commit
      Records::ControlBrowserSession.update(c).set(revoked_at: now).where(account_id: account, revoked_at: nil).commit
      Records::ControlToken.update(c).set(revoked_at: now).where(account_id: account, revoked_at: nil).commit
      Records::LicensedAccessToken.update(c).set(revoked_at: now).where(account_id: account, revoked_at: nil).commit
      c.exec("UPDATE authly_clients SET revoked_at=now(),revision=revision+1 WHERE account_id=$1", account)
      Records::LicensedOauthCode.delete(c).where(account_id: account).commit
      c.exec("DELETE FROM authly_states WHERE payload->>'account_id'=$1", account.to_s)
    end

    private def guard(account : Int64) : Nil
      raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("mfa:account:#{account}", 10, 900)
    end

    private def recovery_codes : Array(String)
      Array.new(10) { Api::Mfa::Base32.encode(Random::Secure.random_bytes(10)).scan(/.{4}/).map(&.[0]).join('-') }
    end

    private def recovery_hash(account : Int64, code : String) : String
      Digest::SHA256.hexdigest("joobqui:mfa-recovery\0#{account}\0#{code.upcase.delete(" -")}")
    end

    private def replace_codes(c : DB::Connection, account : Int64, codes : Array(String)) : Nil
      Records::AuthlyRecoveryCode.delete(c).where(account_id: account).commit
      codes.each { |code| Records::AuthlyRecoveryCode.insert(c).values(code_hash: recovery_hash(account, code), account_id: account).commit }
    end

    private def audit(c : DB::Connection, account : Int64, action : String) : Nil
      c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) SELECT organization_id,$2,$3,'success' FROM organization_memberships WHERE account_id=$1", account, "account:#{account}", action)
    end
  end
end
