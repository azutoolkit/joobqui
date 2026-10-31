require "pg"
require "digest/sha256"
require "./tenancy"
require "./job_ports"
require "./secret_box"

module JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

  # Explicit mappings keep persistence out of domain records. All stores share
  # the process's one bounded crystal-db pool; no per-request Database instances.
  class PostgresOrganizations < T::OrganizationStore
    def initialize(@db : DB::Database); end

    def create(slug : String, name : String) : T::Organization
      @db.query_one("INSERT INTO organizations(id,slug,name) VALUES ($1,$2,$3) RETURNING id,slug,name", UUID.random, slug, name) do |r|
        T::Organization.new(r.read(UUID), r.read(String), r.read(String))
      end
    end

    def grant(organization_id : UUID, account_id : Int64, role : T::Role) : T::Membership
      @db.exec("INSERT INTO organization_memberships(organization_id,account_id,role) VALUES ($1,$2,$3) ON CONFLICT (organization_id,account_id) DO UPDATE SET role=EXCLUDED.role", organization_id, account_id, role.to_s.downcase)
      T::Membership.new(organization_id, account_id, role)
    end

    def membership(organization_id : UUID, account_id : Int64) : T::Membership?
      role = @db.query_one?("SELECT role FROM organization_memberships WHERE organization_id=$1 AND account_id=$2", organization_id, account_id, as: String)
      role ? T::Membership.new(organization_id, account_id, T::Role.parse(role)) : nil
    end
  end

  class PostgresEnvironments < T::EnvironmentStore
    COLUMNS = "id,organization_id,slug,name,sealed_credentials,credential_revision,status,probe_summary::text"

    def initialize(@db : DB::Database, @box : SecretBox); end

    def create(organization_id : UUID, slug : String, name : String, credentials : String) : T::Environment
      scope = T::Scope.new(organization_id, UUID.random)
      @db.query_one("INSERT INTO environments(id,organization_id,slug,name,sealed_credentials) VALUES ($1,$2,$3,$4,$5) RETURNING #{COLUMNS}", scope.environment_id, organization_id, slug, name, @box.seal(credentials, scope)) { |r| decode(r) }
    end

    def find(scope : T::Scope) : T::Environment?
      @db.query_one?("SELECT #{COLUMNS} FROM environments WHERE organization_id=$1 AND id=$2", scope.organization_id, scope.environment_id) { |r| decode(r) }
    end

    def list(organization_id : UUID) : Array(T::Environment)
      @db.query_all("SELECT #{COLUMNS} FROM environments WHERE organization_id=$1 ORDER BY slug", organization_id) { |r| decode(r) }
    end

    def page(organization_id : UUID, limit : Int32, offset : Int32) : Array(T::Environment)
      @db.query_all("SELECT #{COLUMNS} FROM environments WHERE organization_id=$1 ORDER BY slug LIMIT $2 OFFSET $3", organization_id, limit, offset) { |r| decode(r) }
    end

    def rotate(scope : T::Scope, credentials : String, expected_revision : Int64) : T::Environment
      @db.query_one?("UPDATE environments SET sealed_credentials=$1, credential_revision=credential_revision+1, status='pending', probe_summary='{}', updated_at=now() WHERE organization_id=$2 AND id=$3 AND credential_revision=$4 RETURNING #{COLUMNS}", @box.seal(credentials, scope), scope.organization_id, scope.environment_id, expected_revision) { |r| decode(r) } || raise T::Conflict.new("Environment changed or is unavailable")
    end

    private def decode(r : DB::ResultSet) : T::Environment
      T::Environment.new(r.read(UUID), r.read(UUID), r.read(String), r.read(String), r.read(String), r.read(Int64), r.read(String), r.read(String))
    end
  end

  class PostgresIdempotency < T::IdempotencyStore
    def initialize(@db : DB::Database); end

    def claim(request : T::IdempotencyRequest) : T::Claim
      id, token = UUID.random, UUID.random
      result = @db.transaction do |tx|
        c = tx.connection
        inserted = c.exec("INSERT INTO idempotency_keys(id,organization_id,environment_id,operation,key,fingerprint,lease_token) VALUES ($1,$2,$3,$4,$5,$6,$7) ON CONFLICT (organization_id,environment_id,operation,key) DO NOTHING", id, request.scope.organization_id, request.scope.environment_id, request.operation, request.key, request.fingerprint, token)
        next T::Claim.new(id, token, "acquired") if inserted.rows_affected == 1
        existing_id, lease, fingerprint, state, status, body, expired, lease_expired = c.query_one(
          "SELECT id,lease_token,fingerprint,state,response_status,response_body,expires_at <= now(),lease_until <= now() FROM idempotency_keys WHERE organization_id=$1 AND environment_id=$2 AND operation=$3 AND key=$4 FOR UPDATE",
          request.scope.organization_id, request.scope.environment_id, request.operation, request.key,
          as: {UUID, UUID, String, String, Int32?, String?, Bool, Bool})
        # Close the SELECT result before issuing another command on this connection.
        if expired
          c.exec("UPDATE idempotency_keys SET id=$1,fingerprint=$2,lease_token=$3,state='processing',response_status=NULL,response_body=NULL,created_at=now(),expires_at=now()+interval '24 hours',lease_until=now()+interval '30 seconds' WHERE id=$4", id, request.fingerprint, token, existing_id)
          T::Claim.new(id, token, "acquired")
        else
          raise T::Conflict.new("Idempotency key belongs to a different request") unless fingerprint == request.fingerprint
          if state == "completed"
            T::Claim.new(existing_id, lease, "replay", status, body)
          elsif lease_expired
            c.exec("UPDATE idempotency_keys SET lease_token=$1,lease_until=now()+interval '30 seconds' WHERE id=$2", token, existing_id)
            T::Claim.new(existing_id, token, "acquired")
          else
            T::Claim.new(existing_id, lease, "in_progress")
          end
        end
      end
      result || raise T::LeaseLost.new("Claim transaction was rolled back")
    end

    def complete(request : T::IdempotencyRequest, claim : T::Claim, status : Int32, body : String) : Nil
      count = @db.exec("UPDATE idempotency_keys SET state='completed',response_status=$1,response_body=$2 WHERE id=$3 AND lease_token=$4 AND organization_id=$5 AND environment_id=$6 AND operation=$7 AND key=$8 AND fingerprint=$9 AND state='processing' AND lease_until>now() AND expires_at>now()", status, body, claim.id, claim.lease_token, request.scope.organization_id, request.scope.environment_id, request.operation, request.key, request.fingerprint).rows_affected
      raise T::LeaseLost.new("Idempotency lease is no longer owned") unless count == 1
    end
  end

  class PostgresAlerts < T::AlertStore
    def initialize(@db : DB::Database); end

    def rules(scope : T::Scope) : Array(String)
      @db.query_all("SELECT definition::text FROM control_alert_rules WHERE organization_id=$1 AND environment_id=$2 ORDER BY id", scope.organization_id, scope.environment_id, as: String)
    end
  end

  class PostgresAudit < T::AuditStore
    def initialize(@db : DB::Database); end

    def append(organization_id : UUID, actor : String, action : String, outcome : String, environment_id : UUID? = nil, job_id : UUID? = nil) : Nil
      @db.exec("INSERT INTO control_audit(organization_id,actor,action,outcome,environment_id,job_id) VALUES ($1,$2,$3,$4,$5,$6)", organization_id, actor, action, outcome, environment_id, job_id)
    end
  end

  class PostgresLeadership < T::Leadership
    def initialize(@db : DB::Database); end

    def with_leader(key : Int64, &block : -> Nil) : Bool
      @db.transaction do |tx|
        acquired = tx.connection.query_one("SELECT pg_try_advisory_xact_lock($1)", key, as: Bool)
        block.call if acquired
        acquired
      end || false
    end
  end

  class PostgresControlState < T::ControlState
    getter organizations : PostgresOrganizations
    getter environments : PostgresEnvironments
    getter idempotency : PostgresIdempotency
    getter alerts : PostgresAlerts
    getter audit : PostgresAudit
    getter leadership : PostgresLeadership

    def initialize(db : DB::Database, box : SecretBox)
      @organizations = PostgresOrganizations.new(db)
      @environments = PostgresEnvironments.new(db, box)
      @idempotency = PostgresIdempotency.new(db)
      @alerts = PostgresAlerts.new(db)
      @audit = PostgresAudit.new(db)
      @leadership = PostgresLeadership.new(db)
    end
  end

  # Opaque random session tokens are hashed before storage. Revocation is shared
  # across replicas and never depends on any customer's engine Redis.
  class PostgresSessions
    def initialize(@db : DB::Database); end

    def issue(account_id : Int64, ttl : Time::Span = 1.hour) : String
      raise ArgumentError.new("Invalid session lifetime") unless ttl > Time::Span.zero && ttl <= 24.hours
      token = Random::Secure.hex(32)
      @db.exec("INSERT INTO control_sessions(token_hash,account_id,expires_at) VALUES ($1,$2,$3)", Digest::SHA256.hexdigest(token), account_id, Time.utc + ttl)
      token
    end

    def authenticate(token : String) : Int64?
      @db.query_one?("SELECT s.account_id FROM control_sessions s JOIN accounts a ON a.id=s.account_id WHERE s.token_hash=$1 AND s.revoked_at IS NULL AND s.expires_at>now() AND a.active=true", Digest::SHA256.hexdigest(token), as: Int64)
    end

    def revoke(token : String) : Nil
      @db.exec("UPDATE control_sessions SET revoked_at=now() WHERE token_hash=$1", Digest::SHA256.hexdigest(token))
    end

    def revoke_account(account_id : Int64) : Nil
      @db.exec("UPDATE control_sessions SET revoked_at=now() WHERE account_id=$1 AND revoked_at IS NULL", account_id)
    end
  end

  class PostgresRateLimits < RateLimiter
    def initialize(@db : DB::Database); end

    # Fixed windows, using the database clock so replicas cannot disagree.
    def allow?(bucket : String, limit : Int32, seconds : Int32 = 60) : Bool
      raise ArgumentError.new("Invalid rate limit") unless limit > 0 && seconds > 0 && bucket.bytesize <= 512
      @db.query_one("INSERT INTO control_rate_limits(bucket,starts_at,requests) VALUES ($1,now(),1) ON CONFLICT (bucket) DO UPDATE SET starts_at=CASE WHEN control_rate_limits.starts_at<=now()-($2 * interval '1 second') THEN now() ELSE control_rate_limits.starts_at END, requests=CASE WHEN control_rate_limits.starts_at<=now()-($2 * interval '1 second') THEN 1 ELSE control_rate_limits.requests+1 END RETURNING requests <= $3", bucket, seconds, limit, as: Bool)
    end
  end
end
