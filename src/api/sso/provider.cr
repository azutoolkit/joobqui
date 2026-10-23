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
  # checked, nothing is followed, every call has a deadline) and kept for a while.
  #
  # Reading what is kept takes a short lock; the network is never touched while it is held. One fetch runs at a time
  # (`@fetching`), and whoever waited for it looks at what it brought before asking again. Fetches of the keys are spaced at
  # least `MIN_REFRESH` apart whatever the reason (they expired, or a token names a key we do not have), so neither a stream of
  # tokens naming made-up keys nor an outage that makes every sign-in retry can make this server hammer the provider. While
  # the provider does not answer, an old copy stands in for up to `STALE_LIMIT`.
  #
  # Times are `Time::Instant`s (a monotonic clock, unaffected by the system clock changing); specs pass their own clock.
  class Provider
    LOG           = ::Log.for("joobqui.sso")
    METADATA_TTL  = 1.hour
    KEYS_TTL      = 1.hour
    STALE_LIMIT   = 24.hours
    MIN_REFRESH   = 1.minute
    RETRY_AFTER   = 10.seconds # after a failed discovery, the next sign-ins fail at once instead of each waiting out the provider
    MAX_KEYS      = 50
    ACCEPT_JSON   = HTTP::Headers{"Accept" => "application/json"}
    ISSUER_SUFFIX = "/.well-known/openid-configuration"

    def initialize(@config : Config, @egress : Notifications::Egress, @clock : -> Time::Instant = -> { Time.instant })
      @lock = Sync::Mutex.new     # guards the fields below, briefly
      @fetching = Sync::Mutex.new # one trip to the provider at a time
      @metadata = nil.as(Metadata?)
      @metadata_at = nil.as(Time::Instant?)
      @metadata_failed_at = nil.as(Time::Instant?)
      @keys = [] of Jose::Key
      @keys_at = nil.as(Time::Instant?)
      @keys_attempt_at = nil.as(Time::Instant?)
    end

    def metadata : Metadata
      fresh_metadata || @fetching.synchronize do
        fresh_metadata || begin
          now = @clock.call
          known, at, failed = @lock.synchronize { {@metadata, @metadata_at, @metadata_failed_at} }
          begin
            raise Unavailable.new("The provider did not answer a moment ago") if failed && now - failed < RETRY_AFTER

            loaded = fetch_metadata
            @lock.synchronize do
              @metadata = loaded
              @metadata_at = now
              @metadata_failed_at = nil
            end
            loaded
          rescue ex : Unavailable
            @lock.synchronize { @metadata_failed_at = now }
            raise ex unless known && at && now - at < STALE_LIMIT

            LOG.warn { "The provider's discovery document could not be refreshed; using the copy kept #{(now - at).total_minutes.to_i} minutes ago" }
            known
          end
        end
      end
    end

    # The key that signed a token with this `kid` (any key of the right algorithm if the token names none and the provider
    # has only one), or nil.
    def key(kid : String?, alg : String) : Jose::Key?
      keys, fetched, attempted = @lock.synchronize { {@keys, @keys_at, @keys_attempt_at} }
      now = @clock.call
      found = pick(keys, kid, alg)
      expired = fetched.nil? || now - fetched >= KEYS_TTL
      return found if found && !expired
      if attempted && now - attempted < MIN_REFRESH # asked a moment ago, for whatever reason: use what is held
        raise Unavailable.new("The provider's keys were not available a moment ago") if keys.empty?

        return found
      end

      jwks_uri = metadata.jwks_uri # before the fetch lock, which `metadata` takes itself
      @fetching.synchronize do
        keys, fetched, attempted = @lock.synchronize { {@keys, @keys_at, @keys_attempt_at} }
        now = @clock.call
        found = pick(keys, kid, alg)
        expired = fetched.nil? || now - fetched >= KEYS_TTL
        return found if found && !expired
        if attempted && now - attempted < MIN_REFRESH
          raise Unavailable.new("The provider's keys were not available a moment ago") if keys.empty?

          return found
        end

        @lock.synchronize { @keys_attempt_at = now }
        begin
          loaded = fetch_keys(jwks_uri)
          @lock.synchronize do
            @keys = loaded
            @keys_at = now
          end
          pick(loaded, kid, alg)
        rescue ex : Unavailable
          raise ex unless fetched && !keys.empty? && now - fetched < STALE_LIMIT

          LOG.warn { "The provider's keys could not be refreshed; using the copy kept #{(now - fetched).total_minutes.to_i} minutes ago" }
          found
        end
      end
    end

    private def fresh_metadata : Metadata?
      @lock.synchronize do
        known = @metadata
        at = @metadata_at
        known if known && at && @clock.call - at < METADATA_TTL
      end
    end

    private def pick(keys : Array(Jose::Key), kid : String?, alg : String) : Jose::Key?
      candidates = keys.select { |key| key.alg == alg && (kid.nil? || key.kid == kid) }
      candidates.size == 1 || (kid && candidates.size >= 1) ? candidates.first : nil
    end

    private def fetch_keys(jwks_uri : String) : Array(Jose::Key)
      document = get_json(jwks_uri)
      list = document["keys"]?.try(&.as_a?) || raise Unavailable.new("The provider's key set has no keys")
      keys = [] of Jose::Key
      list.first(MAX_KEYS).each do |jwk|
        keys << Jose::Key.from_jwk(jwk)
      rescue Rejected
        # a key we cannot use (another type, too small): the others still count
      end
      raise Unavailable.new("The provider's key set has no usable key") if keys.empty?

      keys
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
