require "./grant"
require "../identity/runtime"

module JoobQUI::Operations
  # A delegated JWT is authority for precisely one operation. Its signature is
  # checked by Authly; a durable unique insertion prevents replay across replicas.
  class AuthlyGrants < GrantCodec
    @configuration : Authly::Configuration

    def initialize(@db : DB::Database, @settings : Identity::Settings, @runtime : Identity::Runtime? = nil, @legacy : Grants? = nil)
      @configuration = Authly::Configuration.new
      @settings.configure(@configuration)
    end

    def sign(claims : Claims) : String
      runtime = @runtime || raise InvalidGrant.new
      extra = {
        "kind" => claims.subject == "fleet" ? "internal_service" : "delegated",
        "organization_id" => claims.organization_id.to_s,
        "environment_id" => claims.environment_id.to_s,
        "role" => claims.role, "browser" => claims.browser,
        "method" => claims.method, "target" => claims.target, "digest" => claims.digest,
      } of String => Authly::AdditionalClaim
      runtime.issue("gateway", claims.subject, "operations:request", "agents/#{claims.environment_id}", Time.unix(claims.expires_at), extra)
    end

    def verify(token : String, org : UUID, env : UUID, method : String, target : String, body : String, now : Time = Time.utc) : Claims
      if token.count('.') == 1
        return @legacy.not_nil!.verify(token, org, env, method, target, body, now) if @legacy && @settings.mode == "dual"
        raise InvalidGrant.new
      end
      raise InvalidGrant.new if token.bytesize > 8192
      audience = "#{@settings.issuer}/agents/#{env}"
      verified = Authly::StrategyTokenVerifier.new(@configuration, audience: audience).verify(token) || raise InvalidGrant.new
      raise InvalidGrant.new unless verified["purpose"].as_s == "agents/#{env}" && verified.client_id == "gateway" && verified.scope?("operations:request")
      raise InvalidGrant.new unless verified["organization_id"].as_s == org.to_s && verified["environment_id"].as_s == env.to_s
      raise InvalidGrant.new unless verified["method"].as_s == method && verified["target"].as_s == target
      raise InvalidGrant.new unless Crypto::Subtle.constant_time_compare(verified["digest"].as_s, Digest::SHA256.hexdigest(body))
      expires = verified["exp"].as_i64
      raise InvalidGrant.new unless expires > now.to_unix && expires <= now.to_unix + 30 && expires - verified["iat"].as_i64 <= 30
      subject = verified.subject || raise InvalidGrant.new
      role = verified["role"].as_s
      browser = verified["browser"].as_bool
      raise InvalidGrant.new unless %w[viewer operator admin].includes?(role) && /\A[a-zA-Z0-9:_-]{1,150}\z/.matches?(subject)
      if verified["kind"].as_s == "internal_service"
        raise InvalidGrant.new unless subject == "fleet" && role == "viewer" && !browser && method == "GET" && %w[/internal/telemetry /metrics].includes?(target)
      else
        raise InvalidGrant.new unless verified["kind"].as_s == "delegated"
      end
      replay = Digest::SHA256.hexdigest("#{@settings.issuer}\0#{audience}\0#{verified.id}")
      @db.transaction do |tx|
        c = tx.connection
        c.exec("DELETE FROM authly_request_replays WHERE key_hash IN (SELECT key_hash FROM authly_request_replays WHERE expires_at<now() LIMIT 100)")
        raise InvalidGrant.new unless c.exec("INSERT INTO authly_request_replays(key_hash,expires_at) VALUES($1,$2) ON CONFLICT(key_hash) DO NOTHING", replay, Time.unix(expires)).rows_affected == 1
      end
      Claims.new(org, env, subject, role, browser, method, target, body, now)
    rescue JSON::ParseException | TypeCastError | KeyError | ArgumentError
      raise InvalidGrant.new
    end
  end
end
