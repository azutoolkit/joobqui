# Portable contracts: no Azu, Redis or SQL dependency. Kept in this application
# until a JoobQ release publishes them (JoobQ Pro is part of the `joobq` shard); never reopen engine singleton state.
module JoobQPro::Tenancy
  enum Role
    Viewer
    Operator
    Admin
  end

  record Organization, id : UUID, slug : String, name : String
  record Membership, organization_id : UUID, account_id : Int64, role : Role
  record Scope, organization_id : UUID, environment_id : UUID
  record IdempotencyRequest, scope : Scope, operation : String, key : String, fingerprint : String
  record Claim, id : UUID, lease_token : UUID, outcome : String,
    response_status : Int32? = nil, response_body : String? = nil

  class Conflict < Exception; end

  class NotFound < Exception; end

  class LeaseLost < Exception; end

  abstract class Readiness
    abstract def ready? : Bool
  end

  abstract class OrganizationStore
    abstract def create(slug : String, name : String) : Organization
    abstract def grant(organization_id : UUID, account_id : Int64, role : Role) : Membership
    abstract def membership(organization_id : UUID, account_id : Int64) : Membership?
  end

  abstract class IdempotencyStore
    abstract def claim(request : IdempotencyRequest) : Claim
    abstract def complete(request : IdempotencyRequest, claim : Claim, status : Int32, body : String) : Nil
  end

  abstract class AuditStore
    abstract def append(organization_id : UUID, actor : String, action : String, outcome : String, environment_id : UUID? = nil, job_id : UUID? = nil) : Nil
  end

  abstract class Leadership
    # The lock is held on one checked-out connection only for the block lifetime.
    abstract def with_leader(key : Int64, &block : -> Nil) : Bool
  end

  abstract class ControlState
    abstract def organizations : OrganizationStore
    abstract def idempotency : IdempotencyStore
    abstract def audit : AuditStore
    abstract def leadership : Leadership
  end
end
