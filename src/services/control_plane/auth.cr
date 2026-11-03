require "./postgres"
require "../identity/runtime"
require "./identity_mfa"

module JoobQUI::ControlPlane
  class PostgresAuthenticator < Authenticator
    getter identity : Identity::Runtime

    def initialize(@db : DB::Database, identity : Identity::Runtime? = nil)
      @identity = identity || Identity::Runtime.default(@db)
    end

    def authenticate(token : String, organization : String?) : Principal?
      claims = @identity.verify(token, "api") || return nil
      if claims["kind"]?.try(&.as_s?) == "machine"
        pair = @identity.machine(token, "api") || return nil
        client = pair[1]
        org, owner = client.organization_id, client.account_id
        return nil unless org && owner && (!organization || organization == org.to_s)
        role = @db.query_one?("SELECT m.role FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 AND m.account_id=$2 AND a.active=true AND a.email_verified=true", org, owner, as: String) || return nil
        return Principal.new(org, owner, JoobQPro::Tenancy::Role.parse(role), client.environment_id, kind: "machine", credential_id: client.id.to_s, scopes: claims.scopes, authly_claims: claims)
      end
      return nil unless claims["kind"]?.try(&.as_s?) == "human"
      principal = authenticate_hash(token, organization) || return nil
      return nil unless claims.subject == "account:#{principal.account_id}"
      mfa = Records::Account.on(@db).where(id: principal.account_id).first!.mfa_enabled
      verified = claims["mfa_verified"]?.try(&.as_bool?) == true
      return nil if mfa && !verified
      enrolling = !mfa && IdentityMfa.required?(@db, principal.account_id)
      Principal.new(principal.organization_id, principal.account_id, principal.role, principal.environment_id, principal.organization_locked, scopes: claims.scopes, mfa_enrolling: enrolling, mfa_verified: verified, authly_claims: claims)
    rescue ArgumentError
      nil
    end

    private def authenticate_hash(token : String, organization : String?) : Principal?
      hash = Digest::SHA256.hexdigest(token)
      row = @db.query_one?("SELECT t.organization_id,t.account_id,m.role,t.environment_id FROM control_tokens t JOIN organization_memberships m ON m.organization_id=t.organization_id AND m.account_id=t.account_id JOIN accounts a ON a.id=t.account_id WHERE t.token_hash=$1 AND t.revoked_at IS NULL AND (t.expires_at IS NULL OR t.expires_at>now()) AND a.active=true AND a.email_verified=true", hash, as: {UUID, Int64, String, UUID?})
      if row
        org, account, role, env = row
        return nil if organization && organization != org.to_s
        return Principal.new(org, account, JoobQPro::Tenancy::Role.parse(role), env)
      end
      browser = @db.query_one?("SELECT b.account_id,b.organization_id,b.environment_id FROM control_browser_sessions b JOIN accounts a ON a.id=b.account_id WHERE b.token_hash=$1 AND b.revoked_at IS NULL AND b.expires_at>now() AND a.active=true AND a.email_verified=true AND (EXISTS(SELECT 1 FROM control_tokens t WHERE t.token_hash=b.source_token_hash AND t.account_id=b.account_id AND t.revoked_at IS NULL AND (t.expires_at IS NULL OR t.expires_at>now())) OR EXISTS(SELECT 1 FROM control_sessions s WHERE s.token_hash=b.source_token_hash AND s.account_id=b.account_id AND s.revoked_at IS NULL AND s.expires_at>now()))", hash, as: {Int64, UUID?, UUID?})
      if browser
        account, locked_org, env = browser
        return nil if locked_org && organization && locked_org.to_s != organization
        selected = locked_org || (organization ? UUID.new(organization) : Records::OrganizationMembership.on(@db).where(account_id: account).order(:organization_id).first.try(&.organization_id))
        return nil unless selected
        role = Records::OrganizationMembership.on(@db).where(organization_id: selected.to_s, account_id: account).first.try(&.role)
        return role ? Principal.new(selected, account, JoobQPro::Tenancy::Role.parse(role), env, organization_locked: !locked_org.nil?) : nil
      end
      return nil unless organization
      org = UUID.new(organization)
      row = @db.query_one?("SELECT s.account_id,m.role FROM control_sessions s JOIN accounts a ON a.id=s.account_id JOIN organization_memberships m ON m.account_id=s.account_id WHERE s.token_hash=$1 AND s.revoked_at IS NULL AND s.expires_at>now() AND a.active=true AND a.email_verified=true AND m.organization_id=$2", hash, org, as: {Int64, String})
      row ? Principal.new(org, row[0], JoobQPro::Tenancy::Role.parse(row[1]), organization_locked: false) : nil
    rescue ArgumentError
      nil
    end

    def issue(organization_id : UUID, account_id : Int64, environment_id : UUID? = nil) : String
      expires = Records.database_time(@db) + 30.days
      token = @identity.issue("token", "account:#{account_id}", "console:read console:write", "api", expires,
        {"kind" => "human", "mfa_verified" => true} of String => Authly::AdditionalClaim)
      Records::ControlToken.insert(@db).values(token_hash: Digest::SHA256.hexdigest(token), organization_id: organization_id.to_s, account_id: account_id, environment_id: environment_id.try(&.to_s), expires_at: expires).commit
      token
    end

    def revoke(token : String) : Nil
      @db.transaction do |tx|
        hash = Digest::SHA256.hexdigest(token)
        now = Records.database_time(tx.connection)
        Records::ControlToken.update(tx).set(revoked_at: now).where(token_hash: hash).commit
        Records::ControlSession.update(tx).set(revoked_at: now).where(token_hash: hash).commit
        Records::ControlBrowserSession.update(tx).set(revoked_at: now).where(token_hash: hash).commit
      end
      Authly.revoke(token) if token.includes?('.')
    end
  end
end

require "../../handlers/control_plane/auth_handler"
