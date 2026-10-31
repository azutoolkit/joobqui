require "azu"
require "digest/sha256"
require "./request_context"
require "./bounded_json"
require "./schema_registry"

module JoobQUI::ControlPlane
  class SubmitJob
    def initialize(@idempotency : JoobQPro::Tenancy::IdempotencyStore, @limiter : RateLimiter, @audit : JoobQPro::Tenancy::AuditStore); end

    def call(tenant : TenantContext, key : String, body : JSON::Any) : {Int32, String}
      raise ApiFailure.new(422, "invalid_idempotency_key") unless /\A[A-Za-z0-9_.:-]{1,200}\z/.matches?(key)
      object = body.as_h
      raise ApiFailure.new(422, "invalid_job_request") unless object.keys.sort == %w[job_type payload queue]
      type, queue, payload = body["job_type"].as_s, body["queue"].as_s, body["payload"]
      raise ApiFailure.new(422, "invalid_job_type") unless /\A[A-Za-z][A-Za-z0-9_:]{0,199}\z/.matches?(type)
      payload.as_h
      %w[jid queue retries max_retries expires status error].each { |name| raise ApiFailure.new(422, "reserved_payload_field") if payload.as_h.has_key?(name) }
      org = tenant.principal.organization_id
      env = tenant.environment.id
      raise ApiFailure.new(429, "rate_limited") unless @limiter.allow?("jobs:principal:#{org}:#{tenant.principal.account_id}", 60) && @limiter.allow?("jobs:environment:#{org}:#{env}", 120)
      fingerprint = Digest::SHA256.hexdigest(canonical(body))
      request = JoobQPro::Tenancy::IdempotencyRequest.new(JoobQPro::Tenancy::Scope.new(org, env), "enqueue", key, fingerprint)
      claim = @idempotency.claim(request)
      return {claim.response_status.not_nil!, claim.response_body.not_nil!} if claim.outcome == "replay"
      raise ApiFailure.new(409, "request_in_progress") if claim.outcome == "in_progress"
      if id = tenant.store.receipt(claim.id, fingerprint)
        response = {job_id: id}.to_json
        @idempotency.complete(request, claim, 202, response)
        @audit.append(org, "account:#{tenant.principal.account_id}", "job.enqueue", "recovered", env, claim.id)
        return {202, response}
      end
      begin
        definition = tenant.store.registry(type) || raise ApiFailure.new(422, "unregistered_job_type")
        raise ApiFailure.new(422, "unregistered_queue") unless queue == definition.queue
        PayloadValidator.new.validate(definition.schema, payload)
      rescue ex : ApiFailure
        # Stable validation failures replay like successful admissions.
        response = {error: {code: ex.code}}.to_json
        @idempotency.complete(request, claim, ex.http_status, response)
        return {ex.http_status, response}
      end
      # No request bodies or credentials in audit. Refuse mutations if intent
      # cannot be recorded. Unknown Redis outcomes retain the recovery identity.
      @audit.append(org, "account:#{tenant.principal.account_id}", "job.enqueue", "pending", env, claim.id)
      fields = payload.as_h.dup
      fields["jid"] = JSON::Any.new(claim.id.to_s)
      fields["queue"] = JSON::Any.new(queue)
      fields["status"] = JSON::Any.new("Enqueued")
      fields["retries"] = JSON::Any.new(definition.retries.to_i64)
      fields["max_retries"] = JSON::Any.new(definition.retries.to_i64)
      fields["expires"] = JSON::Any.new(Time.utc.to_unix_ms + definition.ttl_ms)
      fields["error"] = JSON::Any.new(nil)
      id = tenant.store.admit(claim.id, fingerprint, queue, fields.to_json)
      response = {job_id: id}.to_json
      @idempotency.complete(request, claim, 202, response)
      @audit.append(org, "account:#{tenant.principal.account_id}", "job.enqueue", "success", env, claim.id)
      {202, response}
    rescue ex : JoobQPro::Tenancy::Conflict
      raise ApiFailure.new(409, "idempotency_conflict")
    rescue ex : JoobQPro::Tenancy::LeaseLost
      raise ApiFailure.new(409, "request_in_progress")
    rescue ex : ApiFailure
      raise ex
    rescue ex : TypeCastError | KeyError | ArgumentError
      raise ApiFailure.new(422, "invalid_job_request")
    end

    private def canonical(value : JSON::Any) : String
      if object = value.as_h?
        "{" + object.keys.sort.map { |key| key.to_json + ":" + canonical(object[key]) }.join(',') + "}"
      elsif array = value.as_a?
        "[" + array.map { |entry| canonical(entry) }.join(',') + "]"
      else
        raise ApiFailure.new(422, "invalid_job_request") if value.as_f?.try { |number| !number.finite? }
        value.to_json
      end
    end
  end

  struct JobRequest
    include Azu::Request
    getter job_type : String
    getter queue : String
    @[URI::Params::Field(ignore: true)]
    getter payload : JSON::Any = JSON::Any.new(nil)
  end

  struct JobResponse
    include Azu::Response

    def initialize(@body : String); end

    def render : String
      @body
    end
  end

  struct JobsEndpoint
    include Azu::Endpoint(JobRequest, JobResponse)

    def initialize(@service : SubmitJob); end

    private def check_contract?(request : HTTP::Request) : Bool
      false # SubmitJob validates the bounded original object, including unknown keys.
    end

    def call : JobResponse
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      body = context.request.body || raise ApiFailure.new(422, "invalid_job_request")
      text = body.gets_to_end
      result, response = @service.call(tenant, context.request.headers["Idempotency-Key"]?.to_s, JSON.parse(text))
      status result
      content_type "application/json"
      JobResponse.new(response)
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end

  class RequestBodyLimiter
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      if context.request.path.starts_with?("/v1/") && %w[POST PUT PATCH DELETE].includes?(context.request.method) && (context.request.method != "DELETE" || (context.request.headers["Content-Length"]?.try(&.to_i64?) || 0_i64) > 0 || context.request.headers.has_key?("Transfer-Encoding"))
        raise ApiFailure.new(415, "unsupported_media_type") unless context.request.headers["Content-Type"]?.to_s.split(';').first.strip.downcase == "application/json"
        if body = context.request.body
          operations = /\A\/v1\/environments\/[0-9a-fA-F-]{36}\/console\//.matches?(context.request.path)
          limit = operations ? 262_144 : 65_536
          text = IO::Memory.new
          IO.copy(body, text, limit + 1)
          raise ApiFailure.new(413, "request_too_large") if text.size > limit
          raise ApiFailure.new(422, "json_too_deep") if !operations && BoundedJSON.depth(text.to_s) > 24
          context.request.body = text.to_s
        end
      end
      call_next(context)
    end
  end
end

module JoobQUI::ControlPlane
  class ApiBoundary
    include HTTP::Handler

    def call(context : HTTP::Server::Context) : Nil
      call_next(context)
    rescue ex : ApiFailure
      respond(context, ex.http_status, ex.code, ex.details)
    rescue
      respond(context, 503, "control_plane_unavailable")
    end

    private def respond(context, status, code, details : JSON::Any? = nil)
      context.response.status_code = status
      context.response.content_type = "application/json"
      context.response.headers["Cache-Control"] = "no-store"
      context.response.headers["Retry-After"] = "60" if status == 429
      context.response.headers["WWW-Authenticate"] = "Bearer" if status == 401
      error = {"code" => JSON::Any.new(code)}
      error["details"] = details if details
      context.response << {error: error}.to_json
    end
  end
end
