require "./console"

module JoobQUI::ControlPlane
  module MembershipManagement
    abstract def members(principal : Principal, offset : Int32) : String
  end

  module AuditReader
    abstract def audit(principal : Principal, offset : Int32) : String
  end

  module TenantSettings
    abstract def settings(principal : Principal) : String
  end

  module TenantSecurity
    abstract def security(principal : Principal, offset : Int32) : String
  end

  module AlertRules
    abstract def alerts(principal : Principal, environment : UUID, offset : Int32) : String
  end

  abstract class ManagementStore
    include MembershipManagement
    include AuditReader
    include TenantSettings
    include TenantSecurity
    include AlertRules

    abstract def change(principal : Principal, resource : String, action : String, id : String, body : JSON::Any) : String
  end

  # HTTP and database independent authorization and bounded input validation.
  class TenantManagement
    def initialize(@store : ManagementStore, @limits : RateLimiter); end

    def call(principal : Principal, resource : String, action : String, id : String, body : JSON::Any, query : URI::Params) : String
      raise ApiFailure.new(403, "token_environment_restricted") if principal.environment_id
      raise ApiFailure.new(429, "rate_limited") unless @limits.allow?("management:#{principal.organization_id}:#{principal.account_id}", 120)
      admin = principal.role == T::Role::Admin
      raise ApiFailure.new(403, "admin_required") if resource == "access" && !admin
      raise ApiFailure.new(403, "forbidden_role") if resource == "audit" && principal.role == T::Role::Viewer
      if action == "read"
        offset = query["offset"]?.to_s.presence || "0"
        raise ApiFailure.new(422, "invalid_page") unless /\A[0-9]{1,6}\z/.matches?(offset) && offset.to_i <= 100000
        case resource
        when "access"   then @store.members(principal, offset.to_i)
        when "audit"    then @store.audit(principal, offset.to_i)
        when "settings" then @store.settings(principal)
        when "security" then @store.security(principal, offset.to_i)
        when "alerts"   then @store.alerts(principal, UUID.new(query["environment"]), offset.to_i)
        else                 raise ApiFailure.new(404, "resource_not_found")
        end
      else
        raise ApiFailure.new(403, "admin_required") unless admin || resource == "alerts" && principal.role == T::Role::Operator
        validate(resource, action, body)
        @store.change(principal, resource, action, id, body)
      end
    rescue ArgumentError | KeyError | TypeCastError
      raise ApiFailure.new(422, "invalid_management_request")
    end

    private def validate(resource, action, body)
      allowed = case {resource, action}
                when {"access", "save"}          then %w[email role]
                when {"access", "remove"}        then %w[]
                when {"settings", "save"}        then %w[name revision]
                when {"settings", "environment"} then %w[name revision enabled]
                when {"security", "create"}      then %w[environment_id]
                when {"security", "revoke"}      then %w[]
                when {"alerts", "save"}          then %w[environment_id name metric threshold enabled revision]
                when {"alerts", "remove"}        then %w[environment_id revision]
                else                                  raise ApiFailure.new(404, "resource_not_found")
                end
      raise ApiFailure.new(422, "invalid_management_request") unless (body.as_h.keys - allowed).empty?
      if body["name"]?
        raise ApiFailure.new(422, "invalid_management_request") unless (1..200).includes?(body["name"].as_s.strip.bytesize)
      end
      if resource == "access" && action == "save"
        email = body["email"].as_s
        raise ApiFailure.new(422, "invalid_management_request") unless (3..254).includes?(email.bytesize) && email.includes?('@') && %w[viewer operator admin].includes?(body["role"].as_s)
      end
      if resource == "alerts" && action == "save"
        raise ApiFailure.new(422, "invalid_management_request") unless %w[dead delayed processed_total completed_total retries_total].includes?(body["metric"].as_s) && (1_i64..1_000_000_000_000_i64).includes?(body["threshold"].as_i64)
        body["enabled"].as_bool
      end
      body["enabled"].as_bool if resource == "settings" && action == "environment"
      body["revision"].as_i64 if %w[settings alerts].includes?(resource)
    end
  end
end

require "../../endpoints/control_plane/management_endpoints"
