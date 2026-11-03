require "../services/operations/agent"
require "../services/operations/grant"
require "../endpoints/api/operations_endpoints"

module JoobQUI::Operations
  class Gate
    include HTTP::Handler

    def initialize(@grants : GrantCodec, @org : UUID, @env : UUID)
      @routes, @dispatch = Endpoints.router(-> { JoobQ::RedisStore.instance.redis })
    end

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
      if @routes.resolve(context)
        @dispatch.call(context)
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
