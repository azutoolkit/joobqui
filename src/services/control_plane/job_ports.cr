require "azu"
require "authly"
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

  class Principal < Azu::Auth::Principal
    getter organization_id : UUID
    getter account_id : Int64
    getter role : JoobQPro::Tenancy::Role
    getter environment_id : UUID?
    getter organization_locked : Bool
    getter kind : String
    getter credential_id : String?
    getter scopes : Array(String)
    getter mfa_enrolling : Bool
    getter mfa_verified : Bool
    getter authly_claims : Authly::Claims?

    def initialize(
      @organization_id : UUID,
      @account_id : Int64,
      @role : JoobQPro::Tenancy::Role,
      @environment_id : UUID? = nil,
      @organization_locked : Bool = true,
      @kind : String = "human",
      @credential_id : String? = nil,
      @scopes : Array(String) = [] of String,
      @mfa_enrolling : Bool = false,
      @mfa_verified : Bool = false,
      @authly_claims : Authly::Claims? = nil,
    )
    end

    def id : String
      @kind == "machine" ? "client:#{@credential_id}" : "account:#{@account_id}"
    end

    def roles : Array(String)
      [@role.to_s.downcase]
    end

    def permissions : Enumerable(String)
      @scopes
    end

    def auth_scheme : Symbol
      @kind == "machine" ? :bearer : :cookie
    end

    def enrolment_pending? : Bool
      @mfa_enrolling
    end

    def mfa_verified? : Bool
      @mfa_verified
    end

    def copy_with(
      organization_id = @organization_id,
      account_id = @account_id,
      role = @role,
      environment_id = @environment_id,
      organization_locked = @organization_locked,
      kind = @kind,
      credential_id = @credential_id,
      scopes = @scopes,
      mfa_enrolling = @mfa_enrolling,
      mfa_verified = @mfa_verified,
      authly_claims = @authly_claims,
    ) : self
      self.class.new(
        organization_id: organization_id,
        account_id: account_id,
        role: role,
        environment_id: environment_id,
        organization_locked: organization_locked,
        kind: kind,
        credential_id: credential_id,
        scopes: scopes,
        mfa_enrolling: mfa_enrolling,
        mfa_verified: mfa_verified,
        authly_claims: authly_claims,
      )
    end

    def_equals_and_hash @organization_id, @account_id, @role, @environment_id, @organization_locked, @kind, @credential_id, @scopes, @mfa_enrolling, @mfa_verified
  end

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
