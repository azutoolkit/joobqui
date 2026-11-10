module JoobQUI::ControlPlane
  abstract class BrowserSessions
    abstract def issue(principal : Principal, source : String, lock_to : UUID? = nil) : String
    abstract def revoke(token : String, principal : Principal) : Nil
  end

  class PostgresBrowserSessions < BrowserSessions
    getter identity : Identity::Runtime

    def initialize(@db : DB::Database, identity : Identity::Runtime? = nil)
      @identity = identity || Identity::Runtime.default(@db)
    end

    # *lock_to* ties the session to one organization although it comes from a sign-in, not an API token: a session
    # opened through an organization's own identity provider must not act in the person's other organizations.
    def issue(principal : Principal, source : String, lock_to : UUID? = nil) : String
      hash = Digest::SHA256.hexdigest(source)
      expires = if principal.organization_locked
                  @db.query_one?("SELECT COALESCE(expires_at,now()+interval '1 hour') FROM control_tokens WHERE token_hash=$1 AND account_id=$2 AND organization_id=$3 AND environment_id IS NOT DISTINCT FROM $4::uuid AND revoked_at IS NULL AND (expires_at IS NULL OR expires_at>now())", hash, principal.account_id, principal.organization_id, principal.environment_id, as: Time)
                else
                  @db.query_one?("SELECT expires_at FROM control_sessions WHERE token_hash=$1 AND account_id=$2 AND revoked_at IS NULL AND expires_at>now()", hash, principal.account_id, as: Time)
                end
      raise ApiFailure.new(401, "unauthenticated") unless expires
      expires = Math.min(expires, Time.utc + 1.hour)
      token = @identity.issue("browser", "account:#{principal.account_id}", "console:read console:write", "api", expires,
        {"kind" => "human", "sid" => hash, "mfa_verified" => principal.mfa_verified} of String => Authly::AdditionalClaim)
      org = principal.organization_locked ? principal.organization_id : lock_to
      @db.transaction do |tx|
        Records::ControlBrowserSession.insert(tx).values(token_hash: Digest::SHA256.hexdigest(token), source_token_hash: hash, account_id: principal.account_id, organization_id: org.try(&.to_s), environment_id: principal.environment_id.try(&.to_s), expires_at: Math.min(expires, Time.utc + 1.hour)).commit
        Records::ControlAudit.insert(tx).values(organization_id: principal.organization_id.to_s, actor: "account:#{principal.account_id}", action: "session.open", outcome: "success").commit
      end
      token
    end

    def revoke(token : String, principal : Principal) : Nil
      @db.transaction do |tx|
        changed = Records::ControlBrowserSession.update(tx).set(revoked_at: Records.database_time(tx.connection)).where(token_hash: Digest::SHA256.hexdigest(token), account_id: principal.account_id, revoked_at: nil).commit.rows_affected
        if changed == 1
          Records::ControlAudit.insert(tx).values(organization_id: principal.organization_id.to_s, actor: "account:#{principal.account_id}", action: "session.close", outcome: "success").commit
        end
      end
      Authly.revoke(token) if token.includes?('.')
    end
  end
end
