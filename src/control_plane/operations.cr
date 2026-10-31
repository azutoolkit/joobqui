require "./redis_store"

module JoobQUI::ControlPlane
  class RedisOperations < OperationsPort
    READ    = {{ read_file("#{__DIR__}/lua/operations_read.lua") }}
    REDRIVE = {{ read_file("#{__DIR__}/lua/dlq_redrive.lua") }}
    PAUSE   = <<-LUA
      if ARGV[1]=='queues' then
        local found=redis.call('ZSCORE','joobqui:queues:v1',ARGV[2])
        if not found then
          local raw=redis.call('GET','joobqui:catalog:v1')
          if raw and #raw<=65536 then
            local catalog=cjson.decode(raw)
            if catalog.version==1 and type(catalog.queues)=='table' then
              for i=1,math.min(#catalog.queues,100) do if catalog.queues[i]==ARGV[2] then found=true end end
            end
          end
        end
        if not found then
          -- Queue existence is sufficient for observed, non-published queues.
          local kind=redis.call('TYPE',ARGV[2]).ok
          if kind~='list' then return 0 end
        end
        if ARGV[3]=='1' then redis.call('SET','joobq:queue:'..ARGV[2]..':paused','1')
        else redis.call('DEL','joobq:queue:'..ARGV[2]..':paused') end
      else
        local raw=redis.call('GET','joobqui:catalog:v1')
        if not raw or #raw>65536 then return 0 end
        local catalog=cjson.decode(raw)
        if catalog.version~=1 or catalog.schedule_controls~=true then return -1 end
        local found=false
        for i=1,math.min(#catalog.schedules,100) do if catalog.schedules[i].id==ARGV[2] then found=true end end
        if not found then return 0 end
        if ARGV[3]=='1' then redis.call('HSETNX','joobqui:schedules:paused',ARGV[2],ARGV[4])
        else redis.call('HDEL','joobqui:schedules:paused',ARGV[2]) end
      end
      return 1
      LUA

    def initialize(@execute : Array(String) -> String?); end

    def read(resource : String, offset : Int32, queue : String, state : String, id : String) : JSON::Any
      text = @execute.call(["EVAL", READ, "0", resource, offset.to_s, queue, state, id]) || raise ApiFailure.new(503, "operations_unavailable")
      raise ApiFailure.new(503, "operations_too_large") if BoundedJSON.depth(text) > 24
      redact(JSON.parse(text))
    rescue ex : JSON::ParseException
      raise ApiFailure.new(503, "operations_invalid_data")
    end

    private def redact(value : JSON::Any) : JSON::Any
      if object = value.as_h?
        object.each do |key, child|
          object[key] = /password|secret|token|credential|authorization|api.?key/i.matches?(key) ? JSON::Any.new("[REDACTED]") : redact(child)
        end
      elsif array = value.as_a?
        array.each_with_index { |child, index| array[index] = redact(child) }
      end
      value
    end

    def redrive(claim : UUID, fingerprint : String, position : Int32, revision : String, jid : String) : Nil
      result = @execute.call(["EVAL", REDRIVE, "0", claim.to_s, fingerprint, position.to_s, revision, jid, Time.utc.to_unix_ms.to_s])
      raise ApiFailure.new(409, "record_changed") if result == "0"
      raise ApiFailure.new(409, "idempotency_conflict") if result == "-2"
      raise ApiFailure.new(422, "job_not_redrivable") unless result == "1"
    end

    def set_paused(resource : String, id : String, paused : Bool, actor : String) : Nil
      record = {by: actor, at: Time.utc.to_rfc3339}.to_json
      result = @execute.call(["EVAL", PAUSE, "0", resource, id, paused ? "1" : "0", record])
      raise ApiFailure.new(409, "schedule_controls_unpublished") if result == "-1"
      raise ApiFailure.new(404, "resource_not_found") unless result == "1"
    end
  end

  class RedisStore
    def operations : OperationsPort
      RedisOperations.new(->(arguments : Array(String)) { command(arguments) })
    end
  end

  class TenantOperations
    RESOURCES = %w[queues jobs dlq workers schedules workflows workflow-graph workflow-builds workflow-archive workflow-schedules]

    def initialize(@limiter : RateLimiter, @audit : JoobQPro::Tenancy::AuditStore, @idempotency : JoobQPro::Tenancy::IdempotencyStore); end

    def read(tenant : TenantContext, resource : String, query : URI::Params) : JSON::Any
      raise ApiFailure.new(404, "resource_not_found") unless RESOURCES.includes?(resource)
      raw_offset = query["offset"]? || "0"
      raise ApiFailure.new(422, "invalid_page") unless /\A[0-9]{1,6}\z/.matches?(raw_offset)
      offset = raw_offset.to_i
      queue = query["queue"]?.to_s
      state = query["state"]? || "waiting"
      id = query["id"]?.to_s
      raise ApiFailure.new(422, "invalid_page") unless (0..100000).includes?(offset)
      raise ApiFailure.new(422, "invalid_queue") unless queue.empty? || /\A[A-Za-z0-9_.:-]{1,100}\z/.matches?(queue)
      raise ApiFailure.new(422, "invalid_state") unless %w[waiting processing delayed].includes?(state)
      raise ApiFailure.new(422, "invalid_identifier") unless id.empty? || /\A[A-Za-z0-9_.:-]{1,200}\z/.matches?(id)
      raise ApiFailure.new(422, "invalid_identifier") if resource == "workflow-builds" && !id.empty? && !/\A[0-9]{1,20}\z/.matches?(id)
      raise ApiFailure.new(422, "invalid_identifier") if resource == "workflow-graph" && id.empty?
      limit(tenant)
      data = tenant.store.operations.read(resource, offset, queue, state, id)
      data.as_h["observed_at"] = JSON::Any.new(Time.utc.to_rfc3339)
      data
    end

    def pause(tenant : TenantContext, resource : String, id : String, paused : Bool) : Nil
      raise ApiFailure.new(403, "forbidden_role") if tenant.principal.role == JoobQPro::Tenancy::Role::Viewer
      raise ApiFailure.new(404, "resource_not_found") unless %w[queues schedules].includes?(resource) && /\A[A-Za-z0-9_.:-]{1,100}\z/.matches?(id)
      limit(tenant)
      actor = "account:#{tenant.principal.account_id}"
      action = "#{resource}.#{paused ? "pause" : "resume"}:#{id}"
      @audit.append(tenant.principal.organization_id, actor, action, "pending", tenant.environment.id)
      tenant.store.operations.set_paused(resource, id, paused, actor)
      @audit.append(tenant.principal.organization_id, actor, action, "success", tenant.environment.id)
    end

    def redrive(tenant : TenantContext, key : String, jid : String, body : JSON::Any) : {Int32, String}
      raise ApiFailure.new(403, "forbidden_role") if tenant.principal.role == JoobQPro::Tenancy::Role::Viewer
      raise ApiFailure.new(422, "invalid_idempotency_key") unless /\A[A-Za-z0-9_.:-]{1,200}\z/.matches?(key)
      raise ApiFailure.new(422, "invalid_redrive_request") unless body.as_h.keys.sort == %w[position revision]
      position, revision = body["position"].as_i, body["revision"].as_s
      raise ApiFailure.new(422, "invalid_redrive_request") unless (0..100000).includes?(position) && /\A[0-9a-f]{40}\z/.matches?(revision) && /\A[A-Za-z0-9_.:-]{1,100}\z/.matches?(jid)
      limit(tenant)
      fingerprint = Digest::SHA256.hexdigest({jid: jid, revision: revision, position: position}.to_json)
      scope = JoobQPro::Tenancy::Scope.new(tenant.principal.organization_id, tenant.environment.id)
      request = JoobQPro::Tenancy::IdempotencyRequest.new(scope, "dlq.redrive", key, fingerprint)
      claim = @idempotency.claim(request)
      return {claim.response_status.not_nil!, claim.response_body.not_nil!} if claim.outcome == "replay"
      raise ApiFailure.new(409, "request_in_progress") if claim.outcome == "in_progress"
      actor = "account:#{tenant.principal.account_id}"
      @audit.append(scope.organization_id, actor, "dlq.redrive", "pending", scope.environment_id, claim.id)
      tenant.store.operations.redrive(claim.id, fingerprint, position, revision, jid)
      response = {job_id: jid}.to_json
      @idempotency.complete(request, claim, 202, response)
      @audit.append(scope.organization_id, actor, "dlq.redrive", "success", scope.environment_id, claim.id)
      {202, response}
    rescue ex : JoobQPro::Tenancy::Conflict
      raise ApiFailure.new(409, "idempotency_conflict")
    rescue ex : JoobQPro::Tenancy::LeaseLost
      raise ApiFailure.new(409, "request_in_progress")
    rescue ex : TypeCastError | KeyError | ArgumentError
      raise ApiFailure.new(422, "invalid_redrive_request")
    end

    private def limit(tenant)
      raise ApiFailure.new(429, "rate_limited") unless @limiter.allow?("operations:#{tenant.principal.organization_id}:#{tenant.environment.id}:#{tenant.principal.account_id}", 120)
    end
  end

  class TenantOperationsEndpoint
    include Azu::Routable

    def initialize(@service : TenantOperations, @resource : String, @paused : Bool? = nil); end

    def call(context : HTTP::Server::Context)
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      unless @paused.nil?
        body = JSON.parse(context.request.body.try(&.gets_to_end) || "{}")
        raise ApiFailure.new(422, "invalid_control_request") unless body.as_h?.try(&.empty?)
      end
      response = if paused = @paused
                   @service.pause(tenant, @resource, context.request.path.split('/')[-2], paused)
                   {ok: true}.to_json
                 elsif @paused == false
                   @service.pause(tenant, @resource, context.request.path.split('/')[-2], false)
                   {ok: true}.to_json
                 else
                   @service.read(tenant, @resource, context.request.query_params).to_json
                 end
      context.response.content_type = "application/json"
      context.response.headers["Cache-Control"] = "no-store"
      context.response << response
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end

  class RedriveEndpoint
    include Azu::Routable

    def initialize(@service : TenantOperations); end

    def call(context : HTTP::Server::Context)
      tenant = context.joobqui_tenant || raise ApiFailure.new(401, "unauthenticated")
      body = JSON.parse(context.request.body.try(&.gets_to_end) || "{}")
      status, response = @service.redrive(tenant, context.request.headers["Idempotency-Key"]?.to_s, context.request.path.split('/')[-2], body)
      context.response.status_code = status
      context.response.content_type = "application/json"
      context.response.headers["Cache-Control"] = "no-store"
      context.response << response
    rescue JSON::ParseException
      raise ApiFailure.new(422, "invalid_json")
    end
  end

  def self.register_operations(app : Azu::App, service : TenantOperations) : Nil
    app.router.post "/v1/environments/:env/dlq/:id/redrive", RedriveEndpoint.new(service)
    TenantOperations::RESOURCES.each do |resource|
      app.router.get "/v1/environments/:env/#{resource}", TenantOperationsEndpoint.new(service, resource)
    end
    %w[queues schedules].each do |resource|
      app.router.post "/v1/environments/:env/#{resource}/:id/pause", TenantOperationsEndpoint.new(service, resource, true)
      app.router.post "/v1/environments/:env/#{resource}/:id/resume", TenantOperationsEndpoint.new(service, resource, false)
    end
  end
end
