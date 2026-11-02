require "./grant"
require "authly"
require "db"
require "../../api/auth"

class HTTP::Server::Context
  property operations_claims : JoobQUI::Operations::Claims?
end

module JoobQUI::Operations
  class Authenticator < JoobQUI::Api::Authenticator
    def authenticate(context : HTTP::Server::Context) : JoobQUI::Api::Principal?
      claims = context.operations_claims || return nil
      JoobQUI::Api::Principal.new(claims.subject, cookie: claims.browser,
        role: JoobQUI::Api::Role.from_wire?(claims.role).not_nil!)
    end
  end

  class Gate
    include HTTP::Handler

    def initialize(@grants : GrantCodec, @org : UUID, @env : UUID); end

    def call(context : HTTP::Server::Context) : Nil
      request = context.request
      unless Operations.allowed?(request.method, request.path)
        context.response.status_code = 404
        return
      end
      body = IO::Memory.new
      request.body.try { |input| IO.copy(input, body, 1_048_577) }
      raise InvalidGrant.new if body.size > 1_048_576
      claims = @grants.verify(request.headers[Grants::HEADER]?.to_s, @org, @env, request.method, request.resource, body.to_s)
      context.operations_claims = claims
      request.body = IO::Memory.new(body.to_s) unless body.empty?
      if request.path == "/internal/telemetry"
        redis = JoobQ::RedisStore.instance.redis
        values = {"processed_total" => redis.hget("joobq:stats:total_processed", "global").try(&.to_i64) || 0_i64,
                  "completed_total" => redis.hget("joobq:stats:total_completed", "global").try(&.to_i64) || 0_i64,
                  "retries_total"   => redis.hget("joobq:stats:total_retries", "global").try(&.to_i64) || 0_i64,
                  "delayed"         => redis.zcard("joobq:delayed_jobs").to_i64,
                  "dead"            => redis.zcard("joobq:dead_letter").to_i64}
        context.response.content_type = "application/json"
        context.response << values.to_json
      elsif request.path == "/api/v1/license"
        context.response.content_type = "application/json"
        context.response << {shared_login: true, configured: true}.to_json
      else
        call_next(context)
      end
    rescue DB::Error | Authly::StoreUnavailable | Authly::VerificationUnavailable
      context.response.status_code = 503
      context.response.content_type = "application/json"
      context.response << %({"error":{"code":"identity_unavailable"}})
    rescue InvalidGrant
      context.response.status_code = 401
      context.response.content_type = "application/json"
      context.response << %({"error":{"code":"invalid_operations_grant"}})
    ensure
      context.operations_claims = nil
    end
  end
end
