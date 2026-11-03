require "authly"
require "crypto/subtle"
require "uuid"
require "./stores"

module JoobQUI::Identity
  record Client, id : UUID, name : String, secret_hash : String, organization_id : UUID?, environment_id : UUID?, account_id : Int64?, scopes : String, revision : Int64

  class Clients
    include Authly::AuthorizableClient

    # Authly's optional device endpoint asks this compatibility interface.
    # No registered JoobQUI client permits device authorization.
    def any?(& : Authly::Client -> Bool) : Bool
      false
    end

    SCOPES = %w[console:read console:write]

    def initialize(@db : DB::Database); end

    def find(id : String) : Client?
      key = UUID.new(id)
      @db.query_one?("SELECT id,name,secret_hash,organization_id,environment_id,account_id,scopes,revision FROM authly_clients WHERE id=$1 AND revoked_at IS NULL", key) do |r|
        Client.new(r.read(UUID), r.read(String), r.read(String), r.read(UUID?), r.read(UUID?), r.read(Int64?), r.read(String), r.read(Int64))
      end
    rescue ArgumentError
      nil
    end

    def authorized?(client_id : String, client_secret : String) : Bool
      client = find(client_id)
      dep = deployment(client_id)
      expected = client.try(&.secret_hash) || dep.try { |row| row[0] } || "0" * 64
      valid = Crypto::Subtle.constant_time_compare(expected, Digest::SHA256.hexdigest(client_secret))
      (!!client || !!dep) && valid && /\A[0-9a-f]{64}\z/.matches?(client_secret)
    end

    def allowed_scopes?(client_id : String, scopes : String) : Bool
      return false if scopes.blank?
      client = find(client_id)
      return scopes.split.includes?("selfhost:operate") && scopes.split.all? { |scope| %w[selfhost:operate openid profile email].includes?(scope) } if deployment(client_id)
      !!client && scopes.split.all? { |scope| client.scopes.split.includes?(scope) }
    end

    def allowed_grant_type?(id : String, grant : String) : Bool
      (grant == "client_credentials" && !find(id).nil?) || (grant == "authorization_code" && !deployment(id).nil?)
    end

    def valid_redirect?(client_id : String, redirect_uri : String) : Bool
      row = deployment(client_id)
      !!row && redirect_uri == "#{row[1]}/api/v1/saas/callback"
    end

    def deployment(id : String) : {String, String, UUID}?
      @db.query_one?("SELECT secret_hash,origin,organization_id FROM licensed_deployments WHERE id=$1 AND disabled_at IS NULL", UUID.new(id), as: {String, String, UUID})
    rescue ArgumentError
      nil
    end

    def create(name : String, organization : UUID?, owner : Int64?, environment : UUID?, scopes : String, actor : Int64? = nil) : {Client, String}
      raise ArgumentError.new("Invalid client name") unless (1..100).includes?(name.bytesize)
      requested = scopes.split.uniq.sort
      allowed = organization ? SCOPES : ["metrics:read"]
      raise ArgumentError.new("Invalid client scopes") if requested.empty? || requested.any? { |scope| !allowed.includes?(scope) }
      raise ArgumentError.new("Organization clients require an owner") if organization && owner.nil?
      raise ArgumentError.new("Metrics clients cannot have an owner or environment") if organization.nil? && (owner || environment)
      id, secret = UUID.random, Random::Secure.hex(32)
      @db.transaction do |tx|
        c = tx.connection
        if organization
          c.query_one("SELECT id FROM organizations WHERE id=$1 FOR UPDATE", organization, as: UUID)
          admin!(c, organization, actor) if actor
          raise ArgumentError.new("Client owner must be an active member") unless c.query_one?("SELECT true FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 AND m.account_id=$2 AND a.active=true", organization, owner, as: Bool)
          if environment
            raise ArgumentError.new("Environment is not in this organization") unless c.query_one?("SELECT true FROM environments WHERE id=$1 AND organization_id=$2 AND status<>'disabled'", environment, organization, as: Bool)
          end
        end
        c.exec("INSERT INTO authly_clients(id,name,secret_hash,organization_id,environment_id,account_id,scopes) VALUES($1,$2,$3,$4,$5,$6,$7)", id, name, Digest::SHA256.hexdigest(secret), organization, environment, owner, requested.join(' '))
        c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES($1,$2,'client.create','success')", organization, "account:#{actor || owner}") if organization
      end
      {find(id.to_s).not_nil!, secret}
    end

    def rotate(id : UUID, organization : UUID?, actor : Int64? = nil) : String
      secret = Random::Secure.hex(32)
      mutate(id, organization, "rotate", actor) do |c|
        c.exec("UPDATE authly_clients SET secret_hash=$2,revision=revision+1 WHERE id=$1", id, Digest::SHA256.hexdigest(secret))
        c.exec("UPDATE authly_tokens SET revoked=true WHERE payload->>'cid'=$1 AND revoked=false", id.to_s)
      end
      secret
    end

    def revoke(id : UUID, organization : UUID?, actor : Int64? = nil) : Nil
      mutate(id, organization, "revoke", actor) do |c|
        c.exec("UPDATE authly_clients SET revoked_at=now(),revision=revision+1 WHERE id=$1", id)
        c.exec("UPDATE authly_tokens SET revoked=true WHERE payload->>'cid'=$1 AND revoked=false", id.to_s)
      end
    end

    private def admin!(c, organization, actor)
      raise ArgumentError.new("Admin required") unless c.query_one?("SELECT true FROM organization_memberships m JOIN accounts a ON a.id=m.account_id WHERE m.organization_id=$1 AND m.account_id=$2 AND m.role='admin' AND a.active=true", organization, actor, as: Bool)
    end

    private def mutate(id, organization, action, actor, &)
      @db.transaction do |tx|
        c = tx.connection
        if organization && actor
          c.query_one("SELECT id FROM organizations WHERE id=$1 FOR UPDATE", organization, as: UUID)
          admin!(c, organization, actor)
        end
        owner = c.query_one?("SELECT account_id FROM authly_clients WHERE id=$1 AND organization_id IS NOT DISTINCT FROM $2::uuid AND revoked_at IS NULL FOR UPDATE", id, organization, as: Int64?)
        raise ArgumentError.new("Client not found") unless c.query_one?("SELECT true FROM authly_clients WHERE id=$1 AND organization_id IS NOT DISTINCT FROM $2::uuid AND revoked_at IS NULL", id, organization, as: Bool)
        yield c
        c.exec("INSERT INTO control_audit(organization_id,actor,action,outcome) VALUES($1,$2,$3,'success')", organization, "account:#{actor || owner}", "client.#{action}") if organization
      end
    end
  end

  class Owners
    include Authly::AuthorizableOwner

    def initialize(@db : DB::Database); end

    def authorized?(username : String, password : String) : Bool
      false # Passwords are authenticated only by the host's MFA-aware login.
    end

    def id_token(user_id : String) : Hash(String, String | Int64)
      account = user_id.lchop("account:").to_i64
      row = @db.query_one?("SELECT username,email FROM accounts WHERE id=$1 AND active=true", account, as: {String, String}) || raise Authly::Error.invalid_grant
      {"sub" => "account:#{account}", "name" => row[0], "email" => row[1], "iat" => Time.utc.to_unix, "exp" => (Time.utc + 1.hour).to_unix} of String => (String | Int64)
    end
  end
end
