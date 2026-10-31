require "./tenancy"

module JoobQUI::ControlPlane
  class ApiFailure < Exception
    getter code : String
    getter http_status : Int32

    getter details : JSON::Any?

    def initialize(@http_status, @code, @details : JSON::Any? = nil)
      super(@code)
    end
  end

  record Principal, organization_id : UUID, account_id : Int64, role : JoobQPro::Tenancy::Role, environment_id : UUID? = nil, organization_locked : Bool = true, kind : String = "human", credential_id : String? = nil, scopes : Array(String) = [] of String, mfa_enrolling : Bool = false, mfa_verified : Bool = false

  abstract class Authenticator
    abstract def authenticate(token : String, organization : String?) : Principal?
  end

  abstract class RateLimiter
    abstract def allow?(bucket : String, limit : Int32, seconds : Int32 = 60) : Bool
  end

  record PublishedJob, queue : String, schema : JSON::Any, retries : Int32, ttl_ms : Int64

  abstract class OperationsPort
    abstract def read(resource : String, offset : Int32, queue : String, state : String, id : String) : JSON::Any
    abstract def redrive(claim : UUID, fingerprint : String, position : Int32, revision : String, jid : String) : Nil
    abstract def set_paused(resource : String, id : String, paused : Bool, actor : String) : Nil
  end

  abstract class EngineStore
    # Segregated optional capability; callers never receive database or Redis drivers.
    def operations : OperationsPort
      raise ApiFailure.new(503, "operations_unsupported")
    end

    def telemetry : JSON::Any
      raise ApiFailure.new(503, "telemetry_unavailable")
    end

    abstract def registry(job_type : String) : PublishedJob?
    abstract def receipt(id : UUID, fingerprint : String) : String?
    abstract def admit(id : UUID, fingerprint : String, queue : String, wire : String) : String
  end

  abstract class StoreLease
    abstract def store : EngineStore
    abstract def close : Nil
  end

  abstract class StoreProvider
    abstract def acquire(environment : JoobQPro::Tenancy::Environment) : StoreLease
  end

  record TenantContext, principal : Principal, environment : JoobQPro::Tenancy::Environment, store : EngineStore
end
