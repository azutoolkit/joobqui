module JoobQUI::Api::Resources
  # Join tokens for workers (Settings → Workers), and the bundle a worker that joined by token fetches.
  #
  # The token routes are for admins in a console session (no API token), each change audited critically. The bundle
  # route authenticates the join token itself: a token that is malformed, unknown, revoked or expired gets the same
  # `401 invalid_join_token`, and each failure counts against the client (`FAILURES_PER_MINUTE`). A token that works
  # is never held back by that count: a client sharing an address with a broken worker still gets its bundle. The
  # token is never logged or audited (only its first characters, `hint`, which the console shows too), nor is the bundle.
  #
  # Every well-formed token also counts against a generous per-client cap on lookups (`LOOKUPS_PER_MINUTE`), checked
  # before the database is asked, so a flood of made-up tokens cannot hold the PostgreSQL pool. A fleet never reaches
  # it: each worker asks once a minute (every 10 s for a few answers while it confirms a change), so 300 a minute is
  # room for some 50 workers confirming at once behind one address, and many more in normal running.
  class WorkerJoin
    FAILURES_PER_MINUTE =  20
    LOOKUPS_PER_MINUTE  = 300
    # A known token that no longer works is audited at most this often (a revoked worker may keep asking for a while).
    REFUSAL_AUDIT_EVERY = 1.hour
    REFUSAL_PREFIX      = "joobqui:worker_join:refused:"
    # The name a token is given: plain text, like an API token's.
    NAME = Tokens::NAME

    def self.throttle : LoginThrottle
      LoginThrottle.shared("worker-join", FAILURES_PER_MINUTE, 1.minute)
    end

    def self.lookups : LoginThrottle
      LoginThrottle.shared("worker-join-lookup", LOOKUPS_PER_MINUTE, 1.minute)
    end

    # True the first time in `REFUSAL_AUDIT_EVERY` a refusal of token *id* is seen (by any instance: the mark is in
    # Redis). Without Redis nothing is audited: a revoked worker asking every minute must not fill the audit log while
    # Redis is down (the refusal is still answered, and counted).
    def self.first_refusal(id : Int64, redis : -> ::Redis::PooledClient = -> { JoobQ::RedisStore.instance.redis }) : Bool
      redis.call.set("#{REFUSAL_PREFIX}#{id}", "1", ex: REFUSAL_AUDIT_EVERY.total_seconds.to_i, nx: true) == "OK"
    rescue
      false
    end

    # *bundle* builds what a worker is sent (the self-hosted server's settings); *tls* says this process
    # serves HTTPS itself; *public_url* is the address the console puts in the worker's command.
    def initialize(@store : Api::WorkerJoin::Store, @bundle : -> Api::WorkerJoin::Bundle, @audit : AuditLog = NoAuditLog.new,
                   @tls : Bool = false, @throttle : LoginThrottle = WorkerJoin.throttle,
                   @public_url : -> String? = -> { ENV["JOOBQUI_PUBLIC_URL"]?.try(&.strip.rstrip('/').presence) },
                   @first_refusal : Int64 -> Bool = ->(id : Int64) { WorkerJoin.first_refusal(id) },
                   @lookups : LoginThrottle = WorkerJoin.lookups)
    end

    def routes(router : Azu::Router) : Nil
      router.endpoint(Endpoints::WorkerJoin::ListEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::WorkerJoin::CreateEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::WorkerJoin::RevokeEndpoint.new(self), prefix: Handler::PREFIX)
      router.endpoint(Endpoints::WorkerJoin::ConfigEndpoint.new(self), prefix: Handler::PREFIX)
    end

    # --- the admin's routes -------------------------------------------------------------------------------------------

    def list : Views::Items(Api::WorkerJoin::Token)
      Views::Items(Api::WorkerJoin::Token).new(@store.list)
    end

    def create(req : Request, name : String, days : JSON::Any?) : Api::WorkerJoin::Created
      name = name.strip
      note = req.audit("worker_join.create", Api.clean(name, 100), nil, critical: true)
      raise Invalid.new("name must be 1 to 64 letters, digits, spaces, dots, @ or hyphens") unless NAME.matches?(name)
      expires = expiry(days)
      secret = Api::WorkerJoin::PREFIX + Random::Secure.hex(32)
      hint = secret[Api::WorkerJoin::PREFIX.size, Api::WorkerJoin::HINT_CHARS]
      # The store counts and inserts in one step, so two admins at once cannot pass the limit.
      token = @store.create(name, BearerTokens.hash(secret), hint, req.principal.name, expires, Api::WorkerJoin::MAX_ACTIVE) ||
              raise Conflict.new("At most #{Api::WorkerJoin::MAX_ACTIVE} join tokens can be active at once; revoke one first.")
      note.detail = "id #{token.id}, #{hint}…, #{expires ? "expires #{expires.to_rfc3339}" : "no expiry"}"
      Api::WorkerJoin::Created.new(token, secret, @public_url.call)
    end

    def revoke(req : Request, id : Int64) : Api::WorkerJoin::Token
      note = req.audit("worker_join.revoke", "id #{id}", critical: true)
      token = @store.revoke(id) || raise NotFound.new("No such join token")
      note.target = Api.clean(token.name, 100)
      note.detail = "id #{id}, #{token.hint}…"
      token
    end

    # When the token stops working, from `expires_in_days` (absent or null: never).
    def expiry(days : JSON::Any?) : Time?
      days.try do |value|
        next nil if value.raw.nil?
        count = value.as_i64? || raise Invalid.new("expires_in_days must be a whole number")
        raise Invalid.new("expires_in_days must be from 1 to #{Api::WorkerJoin::MAX_DAYS}") unless count.in?(1_i64..Api::WorkerJoin::MAX_DAYS.to_i64)
        Time.utc + count.days
      end
    end

    # --- the worker's route -------------------------------------------------------------------------------------------

    def config(req : Request) : Endpoints::WorkerJoin::BundleAnswer
      raise Api.error(403, "https_required", "Join tokens are only accepted over HTTPS (or from this host). Behind a proxy that ends TLS, set JOOBQUI_CLIENT_IP_HEADER on the server.") unless secure?(req)
      client = Api.client_network(req.client)
      token = authenticate(req, client)
      first = token.last_used_at.nil?
      @store.touch(token.id, req.client)
      record(req, token, "worker_join.first_use", nil, "success") if first
      bundle = @bundle.call
      Endpoints::WorkerJoin::BundleAnswer.new(bundle, matches?(req.context.request.headers["If-None-Match"]?, bundle.etag))
    end

    # The token's row, or a refusal (`refuse`). The token is checked before the failure count, so a working one is
    # never refused for the client's failures; a malformed one is refused without a lookup, and a well-formed one only
    # while the client is under `LOOKUPS_PER_MINUTE`. A known token that no longer works is audited (once an hour per
    # token, and not while the client is held back).
    private def authenticate(req : Request, client : String) : Api::WorkerJoin::Token
      presented = req.context.request.headers["Authorization"]?.try(&.lchop?("Bearer ")).try(&.strip)
      refuse(client) unless presented && Api::WorkerJoin::FORMAT.matches?(presented)
      if wait = @lookups.attempt(client)
        raise TooManyRequests.new(wait)
      end
      hash = BearerTokens.hash(presented)
      found = @store.find(hash)
      refuse(client) unless found && Crypto::Subtle.constant_time_compare(found.hash.to_slice, hash.to_slice)
      token = found.token
      unless token.active?
        held_back(client)
        record(req, token, "worker_join.refused", token.status, "denied") if @first_refusal.call(token.id)
        refuse(client)
      end
      token
    end

    # `429` while the client has used up its failures (counting nothing more), else the uniform `401`, counted.
    private def refuse(client : String) : NoReturn
      held_back(client)
      @throttle.failed(client)
      raise Api.error(401, "invalid_join_token", "The join token is not valid.")
    end

    private def held_back(client : String) : Nil
      if wait = @throttle.retry_after(client)
        raise TooManyRequests.new(wait)
      end
    end

    # HTTPS (this process's own, or a TLS proxy's `X-Forwarded-Proto` when a trusted proxy is declared with
    # `JOOBQUI_CLIENT_IP_HEADER`; `Forwarded` is not read), or a caller on this host (`local?`).
    private def secure?(req : Request) : Bool
      return true if @tls
      if Request.client_ip_header && req.context.request.headers["X-Forwarded-Proto"]?.try(&.split(',').first.strip.downcase) == "https"
        return true
      end
      WorkerJoin.local?(req.context.request)
    end

    # The socket's peer is a loopback address and nothing says it forwards someone else: a proxy on this host sets
    # `Forwarded`, an `X-Forwarded-*` header or the declared client address header, and its callers are not local.
    def self.local?(request : HTTP::Request) : Bool
      configured = Request.client_ip_header.try(&.downcase)
      request.headers.each do |name, _|
        header = name.downcase
        return false if header == "forwarded" || header.starts_with?("x-forwarded-") || header == configured
      end
      peer = request.remote_address.try(&.as?(Socket::IPAddress)) || return false
      loopback?(peer.address)
    end

    def self.loopback?(address : String) : Bool
      Socket::IPAddress.new(address.lchop("::ffff:"), 0).loopback?
    rescue Socket::Error
      false
    end

    private def matches?(header : String?, etag : String) : Bool
      return false unless header
      header.split(',').any? { |item| item.strip.lchop("W/") == etag }
    end

    private def record(req : Request, token : Api::WorkerJoin::Token, action : String, detail : String?, outcome : String) : Nil
      @audit.record("worker-join:#{Api.clean(token.name, 100)}", "", req.client, action, Api.clean(token.name, 100),
        [detail, "id #{token.id}, #{token.hint}…"].compact.join("; "), outcome, req.context.response.headers["X-Request-Id"]? || "")
    end
  end
end
