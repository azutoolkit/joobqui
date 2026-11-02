require "./postgres"
require "../services/identity/runtime"

module JoobQUI::ControlPlane
  abstract class BrowserSessions
    abstract def issue(principal : Principal, source : String) : String
    abstract def revoke(token : String, principal : Principal) : Nil
  end

  class PostgresBrowserSessions < BrowserSessions
    def initialize(@db : DB::Database, @identity : Identity::Runtime? = nil); end

    def issue(principal : Principal, source : String) : String
      hash = Digest::SHA256.hexdigest(source)
      expires = if principal.organization_locked
                  @db.query_one?("SELECT COALESCE(expires_at,now()+interval '1 hour') FROM control_tokens WHERE token_hash=$1 AND account_id=$2 AND organization_id=$3 AND environment_id IS NOT DISTINCT FROM $4::uuid AND revoked_at IS NULL AND (expires_at IS NULL OR expires_at>now())", hash, principal.account_id, principal.organization_id, principal.environment_id, as: Time)
                else
                  @db.query_one?("SELECT expires_at FROM control_sessions WHERE token_hash=$1 AND account_id=$2 AND revoked_at IS NULL AND expires_at>now()", hash, principal.account_id, as: Time)
                end
      raise ApiFailure.new(401, "unauthenticated") unless expires
      expires = Math.min(expires, Time.utc + 1.hour)
      token = if (identity = @identity) && identity.settings.issue?
                identity.issue("browser", "account:#{principal.account_id}", "console:read console:write", "api", expires,
                  {"kind" => "human", "sid" => hash, "mfa_verified" => principal.mfa_verified} of String => Authly::AdditionalClaim)
              else
                Random::Secure.hex(32)
              end
      org = principal.organization_locked ? principal.organization_id : nil
      @db.transaction do |tx|
        Records::ControlBrowserSession.insert(tx).values(token_hash: Digest::SHA256.hexdigest(token), source_token_hash: hash, account_id: principal.account_id, organization_id: org.try(&.to_s), environment_id: principal.environment_id.try(&.to_s), expires_at: Math.min(expires, Time.utc + 1.hour)).commit
        tx.connection.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES ($1,$2,'session.open','success')", principal.organization_id, "account:#{principal.account_id}")
      end
      token
    end

    def revoke(token : String, principal : Principal) : Nil
      @db.transaction do |tx|
        changed = tx.connection.exec("UPDATE control_browser_sessions SET revoked_at=now() WHERE token_hash=$1 AND account_id=$2 AND revoked_at IS NULL", Digest::SHA256.hexdigest(token), principal.account_id).rows_affected
        if changed == 1
          tx.connection.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES ($1,$2,'session.close','success')", principal.organization_id, "account:#{principal.account_id}")
        end
      end
    end
  end
end
