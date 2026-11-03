require "../services/api/mfa/totp"
require "../services/api/notifications/secret_box"
require "./auth"

module JoobQUI::ControlPlane
  class IdentityMfa
    def initialize(@db : DB::Database, @limits : RateLimiter, @box : Api::Notifications::SecretBox); end

    def self.required?(db : DB::Database, account : Int64) : Bool
      Identity::Policy.mfa_required?(db, account)
    end

    def challenge(account : Int64, organization : String?) : String
      token = Random::Secure.hex(32)
      @db.exec("INSERT INTO authly_states(key_hash,payload,expires_at) VALUES($1,$2::jsonb,now()+interval '5 minutes')", Digest::SHA256.hexdigest(token), {purpose: "mfa", account_id: account, organization_id: organization}.to_json)
      token
    end

    def complete(challenge : String, code : String, peer : String) : {Int64, String?}
      raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("mfa:peer:#{Digest::SHA256.hexdigest(peer)}", 30, 300)
      raise ApiFailure.new(401, "mfa_challenge_invalid") unless /\A[0-9a-f]{64}\z/.matches?(challenge)
      hash = Digest::SHA256.hexdigest(challenge)
      text = @db.query_one?("UPDATE authly_states SET attempts=attempts+1 WHERE key_hash=$1 AND expires_at>now() AND attempts<5 AND payload->>'purpose'='mfa' RETURNING payload::text", hash, as: String) || raise ApiFailure.new(401, "mfa_challenge_invalid")
      state = JSON.parse(text)
      account = state["account_id"].as_i64
      verify(account, code)
      raise ApiFailure.new(401, "mfa_challenge_invalid") unless @db.exec("DELETE FROM authly_states WHERE key_hash=$1 AND expires_at>now()", hash).rows_affected == 1
      {account, state["organization_id"]?.try(&.as_s?)}
    end

    def status(account : Int64) : String
      row = @db.query_one?("SELECT enabled FROM authly_factors WHERE account_id=$1", account, as: Bool)
      codes = @db.query_one("SELECT count(*) FROM authly_recovery_codes WHERE account_id=$1", account, as: Int64)
      {enabled: row == true, recovery_codes: codes, required: IdentityMfa.required?(@db, account), pending_setup: row == false}.to_json
    end

    def setup(account : Int64) : String
      secret = Api::Mfa::Totp.generate_secret
      sealed = @box.seal(secret, "mfa:#{account}")
      changed = @db.exec("INSERT INTO authly_factors(account_id,secret) VALUES($1,$2) ON CONFLICT(account_id) DO UPDATE SET secret=EXCLUDED.secret WHERE authly_factors.enabled=false", account, sealed).rows_affected
      raise ApiFailure.new(409, "mfa_already_enabled") unless changed == 1
      email = @db.query_one("SELECT email FROM accounts WHERE id=$1", account, as: String)
      {secret: secret, uri: Api::Mfa::Totp.uri("JoobQ Console", email, secret)}.to_json
    end

    def enable(account : Int64, code : String) : String
      guard(account)
      codes = recovery_codes
      @db.transaction do |tx|
        c = tx.connection
        sealed = c.query_one?("SELECT secret FROM authly_factors WHERE account_id=$1 AND enabled=false FOR UPDATE", account, as: String) || raise ApiFailure.new(409, "mfa_setup_required")
        step = Api::Mfa::Totp.match(@box.open(sealed, "mfa:#{account}"), code, Time.utc) || raise ApiFailure.new(401, "mfa_code_invalid")
        c.exec("UPDATE authly_factors SET enabled=true,last_step=$2 WHERE account_id=$1", account, step)
        c.exec("UPDATE accounts SET mfa_enabled=true WHERE id=$1", account)
        replace_codes(c, account, codes)
        audit(c, account, "mfa.enable")
      end
      {recovery_codes: codes}.to_json
    end

    def verify(account : Int64, code : String) : Nil
      guard(account)
      sealed = @db.query_one?("SELECT secret FROM authly_factors WHERE account_id=$1 AND enabled=true", account, as: String) || raise ApiFailure.new(503, "mfa_secret_unavailable")
      if /\A[0-9]{6}\z/.matches?(code)
        step = Api::Mfa::Totp.match(@box.open(sealed, "mfa:#{account}"), code, Time.utc)
        return if step && @db.exec("UPDATE authly_factors SET last_step=$2 WHERE account_id=$1 AND enabled=true AND (last_step IS NULL OR last_step<$2)", account, step).rows_affected == 1
      elsif code.bytesize <= 100
        return if @db.exec("DELETE FROM authly_recovery_codes WHERE account_id=$1 AND code_hash=$2", account, recovery_hash(account, code)).rows_affected == 1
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
      hash = @db.query_one("SELECT password_hash FROM accounts WHERE id=$1 AND active=true", account, as: String)
      raise ApiFailure.new(401, "invalid_credentials") unless Crypto::Bcrypt::Password.new(hash).verify(password)
      verify(account, code)
      @db.transaction do |tx|
        c = tx.connection
        c.exec("DELETE FROM authly_factors WHERE account_id=$1", account)
        c.exec("DELETE FROM authly_recovery_codes WHERE account_id=$1", account)
        c.exec("UPDATE accounts SET mfa_enabled=false WHERE id=$1", account)
        revoke(c, account)
        audit(c, account, "mfa.disable")
      end
    end

    def revoke(c : DB::Connection, account : Int64) : Nil
      %w[control_sessions control_browser_sessions control_tokens licensed_access_tokens].each { |table| c.exec("UPDATE #{table} SET revoked_at=now() WHERE account_id=$1 AND revoked_at IS NULL", account) }
      c.exec("UPDATE authly_clients SET revoked_at=now(),revision=revision+1 WHERE account_id=$1", account)
      c.exec("DELETE FROM licensed_oauth_codes WHERE account_id=$1", account)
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
      c.exec("DELETE FROM authly_recovery_codes WHERE account_id=$1", account)
      codes.each { |code| c.exec("INSERT INTO authly_recovery_codes(code_hash,account_id) VALUES($1,$2)", recovery_hash(account, code), account) }
    end

    private def audit(c : DB::Connection, account : Int64, action : String) : Nil
      c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) SELECT organization_id,$2,$3,'success' FROM organization_memberships WHERE account_id=$1", account, "account:#{account}", action)
    end
  end
end
