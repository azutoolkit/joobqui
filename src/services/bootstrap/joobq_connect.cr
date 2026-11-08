require "base64"
require "digest/sha256"
require "http/client"
require "json"
require "random/secure"
require "./setup_server"

module JoobQUI::Bootstrap
  # "Sign in with JoobQ" against the licence portal: PKCE + state out, the one-time code back, the licence key fetched
  # over the back channel and verified against the keys compiled into this binary before it is kept.
  class JoobQConnect < Connector
    PORTAL     = "https://app.joobq.io"
    PORTAL_ENV = "JOOBQUI_PORTAL_URL"

    # The portal this binary connects to. Only builds that may override their licence keys (development and CI) may
    # point it elsewhere, for the same reason: a customer-chosen portal could hand out licences of its own.
    def self.portal(env = ENV) : String
      if Licensing::TrustedKeys::OVERRIDE_ALLOWED && (url = env[PORTAL_ENV]?.try(&.strip.presence))
        return url.rstrip('/')
      end
      PORTAL
    end

    def initialize(@portal : String = JoobQConnect.portal, @public_keys : Hash(String, String)? = JoobQConnect.trusted_keys)
    end

    def self.trusted_keys : Hash(String, String)?
      Licensing::TrustedKeys.resolve
    rescue Licensing::Failure
      nil
    end

    def start(origin : String, name : String) : Started
      state = Random::Secure.urlsafe_base64(32, padding: false)
      verifier = Random::Secure.urlsafe_base64(48, padding: false)
      challenge = Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false)
      params = URI::Params{"origin" => origin, "challenge" => challenge, "state" => state}
      params["name"] = name[0, 100] unless name.empty?
      Started.new("#{@portal}/ui/connect?#{params}", state, verifier)
    end

    def finish(code : String, verifier : String, origin : String) : Connected
      raise Refused.new("invalid_enrollment_code", "The portal sent no usable code.") unless /\A[A-Za-z0-9_-]{43}\z/.matches?(code)
      key = redeem(code, verifier)
      keys = @public_keys || raise Refused.new("untrusted_license_signer", "This binary has no licence verification key.")
      settings = begin
        Licensing::Settings.from_smart_token(key, source: "joobq", public_keys: keys)
      rescue Licensing::Failure
        raise Refused.new("untrusted_license_signer", "The licence the portal sent could not be verified.")
      end
      raise Refused.new("untrusted_license_signer", "The licence the portal sent could not be verified.") unless settings.verified?
      unless settings.origin == Licensing.origin(origin)
        raise Refused.new("license_origin_mismatch", "The licence was issued for another address.")
      end
      claims = settings.smart_token.not_nil!.claims
      Connected.new(key, settings.organization_id.to_s, claims.tier, settings.origin)
    rescue ex : Licensing::Failure
      raise Refused.new(ex.code, "The licence could not be verified.")
    end

    # A saved licence this binary verifies, described; nil otherwise (then the admin signs in again).
    def describe(license_key : String) : Connected?
      keys = @public_keys || return nil
      settings = Licensing::Settings.from_smart_token(license_key, source: "joobq", public_keys: keys)
      return nil unless settings.verified?
      Connected.new(license_key, settings.organization_id.to_s, settings.smart_token.not_nil!.claims.tier, settings.origin)
    rescue Licensing::Failure
      nil
    end

    private def redeem(code : String, verifier : String) : String
      uri = URI.parse(@portal)
      client = HTTP::Client.new(uri)
      client.connect_timeout = 5.seconds
      client.read_timeout = 10.seconds
      begin
        response = client.post("/v1/licensing/enrollments/token",
          HTTP::Headers{"Content-Type" => "application/json", "Accept" => "application/json"},
          {code: code, code_verifier: verifier}.to_json)
        case response.status_code
        when 200
          JSON.parse(response.body)["license_key"].as_s
        when 400, 404, 422
          raise Refused.new("invalid_enrollment_code", "The sign-in expired or was already used. Start again.")
        when 402
          raise Refused.new("paid_license_required", "Your organization needs an active paid self-hosted licence.")
        else
          raise Refused.new("license_service_unavailable", "The JoobQ portal could not be reached.")
        end
      ensure
        client.close
      end
    rescue ex : Refused
      raise ex
    rescue ex : IO::Error | Socket::Error | JSON::ParseException | KeyError | TypeCastError | OpenSSL::Error
      raise Refused.new("license_service_unavailable", "The JoobQ portal could not be reached.")
    end
  end
end
