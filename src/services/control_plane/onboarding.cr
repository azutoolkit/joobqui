require "./durability"
require "../../requests/control_plane/onboarding_requests"

module JoobQUI::ControlPlane
  abstract class CredentialReader
    abstract def open(sealed : String, scope : JoobQPro::Tenancy::Scope) : String
  end

  abstract class EnvironmentRegistration
    abstract def create_verified(organization_id : UUID, slug : String, name : String, credentials : String, summary : String) : JoobQPro::Tenancy::Environment
    abstract def rotate_verified(scope : JoobQPro::Tenancy::Scope, credentials : String, revision : Int64, summary : String) : JoobQPro::Tenancy::Environment
    abstract def observe(scope : JoobQPro::Tenancy::Scope, revision : Int64, status : String, summary : String) : Bool
  end

  abstract class PoolRetirement
    abstract def retire(environment : JoobQPro::Tenancy::Environment) : Nil
  end

  class SealedCredentialReader < CredentialReader
    def initialize(@box : SecretBox); end

    def open(sealed : String, scope : JoobQPro::Tenancy::Scope) : String
      @box.open(sealed, scope)
    end
  end

  class PooledRetirement < PoolRetirement
    def initialize(@provider : RedisStoreProvider); end

    def retire(environment : JoobQPro::Tenancy::Environment) : Nil
      @provider.retire(environment)
    end
  end

  class EnvironmentOnboarding
    def initialize(@directory : JoobQPro::Tenancy::Directory, @registration : EnvironmentRegistration,
                   @credentials : CredentialReader, @probe : EnvironmentProbe,
                   @pools : PoolRetirement, @limits : RateLimiter, @audit : JoobQPro::Tenancy::AuditStore); end

    def call(principal : Principal, action : String, id : String?, input : JSON::Any) : Tuple(Int32, String)
      # Authorization precedes parsing, decryption, probing, or pool work.
      raise ApiFailure.new(403, "admin_required") unless principal.role.admin?
      raise ApiFailure.new(403, "token_environment_restricted") if principal.environment_id && id != principal.environment_id.to_s
      raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("environment-admin:#{principal.organization_id}:#{principal.account_id}", 10)
      environment : JoobQPro::Tenancy::Environment? = nil
      scope : JoobQPro::Tenancy::Scope? = nil
      if id
        scope = JoobQPro::Tenancy::Scope.new(principal.organization_id, UUID.new(id))
        environment = @directory.find(scope)
        raise ApiFailure.new(404, "environment_not_found") unless environment && environment.organization_id == scope.organization_id && environment.id == scope.environment_id && environment.status != "disabled"
      end
      case action
      when "create"
        create_req = EnvironmentCreateRequest.from_payload(input)
      when "rotate"
        rotate_req = EnvironmentRotateRequest.from_payload(input)
        raise ApiFailure.new(409, "environment_revision_changed") unless rotate_req.expected_revision == environment.not_nil!.credential_revision
      when "probe"
        EnvironmentProbeRequest.from_payload(input)
      else
        OnboardingRequest.validate_empty!(input)
      end
      credentials = action == "refresh" ? @credentials.open(environment.not_nil!.sealed_credentials, scope.not_nil!) : input["redis_url"].as_s
      endpoint = RedisEndpoint.parse(credentials)
      @audit.append(principal.organization_id, "account:#{principal.account_id}", "environment.#{action}", "pending", environment.try(&.id))
      begin
        report = @probe.call(endpoint)
      rescue ex : ApiFailure
        if action == "refresh"
          @registration.observe(scope.not_nil!, environment.not_nil!.credential_revision, "disconnected", {connected: false, observed_at: Time.utc, reasons: [ex.code]}.to_json)
        end
        @audit.append(principal.organization_id, "account:#{principal.account_id}", "environment.#{action}", "failed", environment.try(&.id))
        raise ex
      end
      summary = report.to_json
      case action
      when "create"
        environment = @registration.create_verified(principal.organization_id, input["slug"].as_s, input["name"].as_s.strip, credentials, summary)
      when "rotate"
        environment = @registration.rotate_verified(scope.not_nil!, credentials, input["expected_revision"].as_i64, summary)
        @pools.retire(environment)
      when "refresh"
        raise ApiFailure.new(409, "environment_revision_changed") unless @registration.observe(scope.not_nil!, environment.not_nil!.credential_revision, "connected", summary)
      end
      @audit.append(principal.organization_id, "account:#{principal.account_id}", "environment.#{action}", "success", environment.try(&.id))
      response = if item = environment
                   {environment_id: item.id.to_s, slug: item.slug, name: item.name, credential_revision: item.credential_revision, status: "connected", report: report}.to_json
                 else
                   {report: report}.to_json
                 end
      {action == "create" ? 201 : 200, response}
    rescue ex : ApiFailure
      raise ex
    rescue JoobQPro::Tenancy::Conflict
      raise ApiFailure.new(409, "environment_conflict")
    rescue ArgumentError | TypeCastError | KeyError
      raise ApiFailure.new(422, "invalid_environment_request")
    end
  end
end
