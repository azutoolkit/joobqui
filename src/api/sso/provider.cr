require "http/headers"
require "json"
require "log"
require "uri"

module JoobQUI::Api::Sso
  # The identity provider cannot be reached or answers nonsense. Never carries the answer itself.
  class Unavailable < Exception
  end

  # What the provider's discovery document gives us.
  record Metadata, authorization_endpoint : String, token_endpoint : String, jwks_uri : String, token_auth_methods : Array(String)

  # The identity provider: its discovery document and its signing keys, fetched through `Egress` (so the address is
  # checked, nothing is followed, every call has a deadline) and kept for a while. The keys are fetched again when a
  # token names one we do not have (the provider rotated), but not more than once a minute, so a stream of tokens
  # naming made-up keys cannot make this server hammer the provider.
  class Provider
    LOG           = ::Log.for("joobqui.sso")
    METADATA_TTL  = 1.hour
    KEYS_TTL      = 1.hour
    STALE_LIMIT   = 24.hours # how long an old copy may stand in while the provider does not answer
    MIN_REFRESH   = 1.minute
    RETRY_AFTER   = 10.seconds # after a failed fetch, the next sign-ins fail at once instead of each waiting out the provider
    MAX_KEYS      = 50
    ACCEPT_JSON   = HTTP::Headers{"Accept" => "application/json"}
    ISSUER_SUFFIX = "/.well-known/openid-configuration"

    def initialize(@config : Config, @egress : Notifications::Egress, @clock : -> Time = -> { Time.utc })
      @lock = Sync::Mutex.new
      @metadata = nil.as(Metadata?)
      @metadata_at = Time.utc
      @keys = [] of Jose::Key
      @keys_at = nil.as(Time?)
      @keys_attempt_at = nil.as(Time?)
      @metadata_failed_at = nil.as(Time?)
    end

    def metadata : Metadata
      @lock.synchronize { metadata_unlocked }
    end

    # The key that signed a token with this `kid` (any key of the right algorithm if the token names none and the provider
    # has only one), or nil. Asks the provider again when it is not among the keys held and a minute has passed.
    def key(kid : String?, alg : String) : Jose::Key?
      @lock.synchronize do
        now = @clock.call
        refresh_keys(now) if @keys_at.nil? || now - @keys_at.not_nil! >= KEYS_TTL
        found = pick(kid, alg)
        return found if found

        attempt = @keys_attempt_at
        if attempt.nil? || now - attempt >= MIN_REFRESH
          refresh_keys(now, forced: true)
          found = pick(kid, alg)
        end
        found
      end
    end

    private def pick(kid : String?, alg : String) : Jose::Key?
      candidates = @keys.select { |key| key.alg == alg && (kid.nil? || key.kid == kid) }
      candidates.size == 1 || (kid && candidates.size >= 1) ? candidates.first : nil
    end

    private def refresh_keys(now : Time, forced : Bool = false) : Nil
      @keys_attempt_at = now
      document = get_json(metadata_unlocked.jwks_uri)
      list = document["keys"]?.try(&.as_a?) || raise Unavailable.new("The provider's key set has no keys")
      keys = [] of Jose::Key
      list.first(MAX_KEYS).each do |jwk|
        keys << Jose::Key.from_jwk(jwk)
      rescue Rejected
        # a key we cannot use (another type, too small): the others still count
      end
      raise Unavailable.new("The provider's key set has no usable key") if keys.empty?

      @keys = keys
      @keys_at = now
    rescue ex : Unavailable
      stale = @keys_at
      raise ex unless stale && now - stale < STALE_LIMIT && !@keys.empty?

      LOG.warn { "The provider's keys could not be refreshed; using the copy from #{stale.to_rfc3339}" }
    end

    # The discovery document from the copy or fetched, for a caller that holds the lock.
    private def metadata_unlocked : Metadata
      known = @metadata
      now = @clock.call
      return known if known && now - @metadata_at < METADATA_TTL

      begin
        failed = @metadata_failed_at
        raise Unavailable.new("The provider did not answer a moment ago") if failed && now - failed < RETRY_AFTER

        fresh = fetch_metadata
        @metadata = fresh
        @metadata_at = now
        fresh
      rescue ex : Unavailable
        @metadata_failed_at = now
        raise ex unless known && now - @metadata_at < STALE_LIMIT

        LOG.warn { "The provider's discovery document could not be refreshed; using the copy from #{@metadata_at.to_rfc3339}" }
        known
      end
    end

    private def fetch_metadata : Metadata
      document = get_json("#{@config.issuer.rstrip('/')}#{ISSUER_SUFFIX}")
      # The document must name the issuer we were configured with: a provider (or an attacker in the middle of a
      # misconfigured address) cannot stand in for another by serving its own document.
      raise Unavailable.new("The discovery document names a different issuer") unless document["issuer"]?.try(&.as_s?) == @config.issuer

      authorization = endpoint(document, "authorization_endpoint")
      token = endpoint(document, "token_endpoint")
      jwks = endpoint(document, "jwks_uri")
      methods = document["token_endpoint_auth_methods_supported"]?.try(&.as_a?).try(&.compact_map(&.as_s?)) || [] of String
      Metadata.new(authorization, token, jwks, methods)
    end

    private def endpoint(document : JSON::Any, name : String) : String
      text = document[name]?.try(&.as_s?) || raise Unavailable.new("The discovery document has no #{name}")
      uri = URI.parse(text)
      secure = uri.scheme == "https" || (@config.allow_private? && uri.scheme == "http")
      raise Unavailable.new("The discovery document's #{name} is not an https address") unless secure && uri.host && uri.user.nil? && uri.password.nil?

      text
    rescue URI::Error
      raise Unavailable.new("The discovery document's #{name} is not a valid address")
    end

    private def get_json(url : String) : JSON::Any
      reply = @egress.get(url, ACCEPT_JSON)
      raise Unavailable.new("The provider answered #{reply.status}") unless reply.status == 200

      JSON.parse(reply.body)
    rescue ex : Notifications::Refused | Notifications::DeliveryFailed
      raise Unavailable.new(ex.message.to_s)
    rescue JSON::ParseException
      raise Unavailable.new("The provider's answer is not JSON")
    end
  end
end
