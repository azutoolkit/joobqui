require "../../models/control_plane"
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
      record = Records::Organization.insert(@db).values(id: UUID.random.to_s, slug: slug, name: name)
        .back(Records::Organization.table_columns.keys).get!(Records::Organization)
      T::Organization.new(record.id!, record.slug, record.name)
    end

    def grant(organization_id : UUID, account_id : Int64, role : T::Role) : T::Membership
      Records::OrganizationMembership.insert(@db).values(organization_id: organization_id.to_s, account_id: account_id, role: role.to_s.downcase)
        .on_conflict(:organization_id, :account_id).do_update(:role).commit
      T::Membership.new(organization_id, account_id, role)
    end

    def membership(organization_id : UUID, account_id : Int64) : T::Membership?
      record = Records::OrganizationMembership.on(@db).where(organization_id: organization_id.to_s, account_id: account_id).first
      record.try { |membership| T::Membership.new(membership.organization_id, membership.account_id, T::Role.parse(membership.role)) }
    end
  end

  class PostgresEnvironments < T::EnvironmentStore
    COLUMNS = "id,organization_id,slug,name,sealed_credentials,credential_revision,status,probe_summary::text"

    def initialize(@db : DB::Database, @box : SecretBox); end

    def create(organization_id : UUID, slug : String, name : String, credentials : String) : T::Environment
      scope = T::Scope.new(organization_id, UUID.random)
      record = Records::Environment.insert(@db).values(id: scope.environment_id.to_s, organization_id: organization_id.to_s, slug: slug, name: name, sealed_credentials: @box.seal(credentials, scope))
        .back(Records::Environment.table_columns.keys).get!(Records::Environment)
      decode(record)
    end

    def find(scope : T::Scope) : T::Environment?
      Records::Environment.on(@db).where(organization_id: scope.organization_id.to_s, id: scope.environment_id.to_s).first.try { |record| decode(record) }
    end

    def list(organization_id : UUID) : Array(T::Environment)
      Records::Environment.on(@db).where(organization_id: organization_id.to_s).order(:slug).all.map { |record| decode(record) }
    end

    def page(organization_id : UUID, limit : Int32, offset : Int32) : Array(T::Environment)
      Records::Environment.on(@db).where(organization_id: organization_id.to_s).order(:slug).limit(limit).offset(offset).all.map { |record| decode(record) }
    end

    def rotate(scope : T::Scope, credentials : String, expected_revision : Int64) : T::Environment
      @db.query_one?("UPDATE environments SET sealed_credentials=$1, credential_revision=credential_revision+1, status='pending', probe_summary='{}', updated_at=now() WHERE organization_id=$2 AND id=$3 AND credential_revision=$4 RETURNING #{COLUMNS}", @box.seal(credentials, scope), scope.organization_id, scope.environment_id, expected_revision) { |r| decode(r) } || raise T::Conflict.new("Environment changed or is unavailable")
    end

    private def decode(record : Records::Environment) : T::Environment
      T::Environment.new(record.id!, record.organization_id, record.slug, record.name, record.sealed_credentials, record.credential_revision, record.status, record.probe_summary.to_json)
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
        inserted = Records::IdempotencyKey.insert(c).values(id: id.to_s, organization_id: request.scope.organization_id.to_s, environment_id: request.scope.environment_id.to_s, operation: request.operation, key: request.key, fingerprint: request.fingerprint, lease_token: token.to_s)
          .on_conflict(:organization_id, :environment_id, :operation, :key).do_nothing.commit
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
      Records::ControlAlertRule.on(@db).where(organization_id: scope.organization_id.to_s, environment_id: scope.environment_id.to_s).order(:id).all.map(&.definition.to_json)
    end
  end

  class PostgresAudit < T::AuditStore
    def initialize(@db : DB::Database); end

    def append(organization_id : UUID, actor : String, action : String, outcome : String, environment_id : UUID? = nil, job_id : UUID? = nil) : Nil
      Records::ControlAudit.insert(@db).values(organization_id: organization_id.to_s, actor: actor, action: action, outcome: outcome, environment_id: environment_id.try(&.to_s), job_id: job_id.try(&.to_s)).commit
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
    def initialize(@db : DB::Database, @identity : Identity::Runtime? = nil); end

    private def runtime : Identity::Runtime
      @identity ||= Identity::Runtime.default(@db)
    end

    def issue(account_id : Int64, ttl : Time::Span = 1.hour) : String
      raise ArgumentError.new("Invalid session lifetime") unless ttl > Time::Span.zero && ttl <= 24.hours
      expires = Time.utc + ttl
      token = runtime.issue("session", "account:#{account_id}", "console:read console:write", "api", expires,
        {"kind" => "human", "mfa_verified" => false} of String => Authly::AdditionalClaim)
      Records::ControlSession.insert(@db).values(token_hash: Digest::SHA256.hexdigest(token), account_id: account_id, expires_at: expires).commit
      token
    end

    def authenticate(token : String) : Int64?
      return nil unless runtime.verify(token, "api")
      @db.query_one?("SELECT s.account_id FROM control_sessions s JOIN accounts a ON a.id=s.account_id WHERE s.token_hash=$1 AND s.revoked_at IS NULL AND s.expires_at>now() AND a.active=true", Digest::SHA256.hexdigest(token), as: Int64)
    end

    def revoke(token : String) : Nil
      Records::ControlSession.update(@db).set(revoked_at: Records.database_time(@db)).where(token_hash: Digest::SHA256.hexdigest(token)).commit
      Authly.revoke(token) if token.includes?('.')
    end

    def revoke_account(account_id : Int64) : Nil
      Records::ControlSession.update(@db).set(revoked_at: Records.database_time(@db)).where(account_id: account_id, revoked_at: nil).commit
      @db.exec("UPDATE authly_tokens SET revoked=true WHERE payload->>'sub'=$1 AND revoked=false", "account:#{account_id}")
    end
  end

  class PostgresRateLimits < RateLimiter
    def initialize(@db : DB::Database); end

    # Fixed windows, using the database clock so replicas cannot disagree.
    def allow?(bucket : String, limit : Int32, seconds : Int32 = 60) : Bool
      raise ArgumentError.new("Invalid rate limit") unless limit > 0 && seconds > 0 && bucket.bytesize <= 512
      Records::ControlRateLimit.allow?(@db, bucket, limit, seconds)
    end
  end
end
