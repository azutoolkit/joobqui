require "base64"
require "http/client"
require "json"
require "./setup_server"

module JoobQUI::Bootstrap
  # Connecting to the licence portal: by device code (`authorize`, then `poll` until the admin approved the user code
  # on the portal) or by enrollment token (`enroll`). The licence key the portal hands out is verified against the keys
  # compiled into this binary, and must be issued for the address this server asked for, before it is kept.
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

    def initialize(@portal : String = JoobQConnect.portal, @public_keys : Hash(String, String)? = JoobQConnect.trusted_keys,
                   @version : String = JoobQUI::VERSION)
    end

    def self.trusted_keys : Hash(String, String)?
      Licensing::TrustedKeys.resolve
    rescue Licensing::Failure
      nil
    end

    def public_key(seed : Bytes) : String
      Licensing::InstallationKey.public_key(seed)
    end

    def authorize(origin : String, name : String, public_key : String) : Authorization
      body = request("/v1/licensing/device/authorize", {origin: origin, name: name[0, Math.min(name.size, 100)], software_version: @version, public_key: public_key}.to_json)
      authorization = Authorization.new(body["device_code"].as_s, body["user_code"].as_s, body["verification_uri"].as_s,
        body["verification_uri_complete"].as_s, body["expires_in"].as_i, body["interval"].as_i)
      # The portal's page, nowhere else: a link the wizard shows must not send the admin to another site.
      unless same_portal?(authorization.verification_uri) && same_portal?(authorization.verification_uri_complete)
        raise Refused.new("license_service_unavailable", "The JoobQ portal answered with an unexpected address.")
      end
      authorization
    rescue ex : KeyError | TypeCastError
      raise Refused.new("license_service_unavailable", "The JoobQ portal could not be reached.")
    end

    def poll(device_code : String, origin : String) : Connected?
      body = request("/v1/licensing/device/token", {device_code: device_code, grant_type: "urn:ietf:params:oauth:grant-type:device_code"}.to_json)
      verified(body["license_key"].as_s, origin, body["organization_name"]?.try(&.as_s?) || "")
    rescue ex : Refused
      return nil if ex.code == "authorization_pending"
      raise ex
    rescue ex : KeyError | TypeCastError
      raise Refused.new("license_service_unavailable", "The JoobQ portal could not be reached.")
    end

    def enroll(token : String, origin : String, name : String, public_key : String) : Connected
      body = request("/v1/licensing/enroll", {token: token, origin: origin, name: name[0, Math.min(name.size, 100)], software_version: @version, public_key: public_key}.to_json)
      verified(body["license_key"].as_s, origin, body["organization_name"]?.try(&.as_s?) || "")
    rescue ex : KeyError | TypeCastError
      raise Refused.new("license_service_unavailable", "The JoobQ portal could not be reached.")
    end

    # A saved licence this binary verifies, described; nil otherwise (then the admin connects again).
    def describe(license_key : String) : Connected?
      keys = @public_keys || return nil
      settings = Licensing::Settings.from_smart_token(license_key, source: "joobq", public_keys: keys)
      return nil unless settings.verified?
      Connected.new(license_key, settings.organization_id.to_s, settings.smart_token.not_nil!.claims.tier, settings.origin)
    rescue Licensing::Failure
      nil
    end

    def disconnect(license_key : String, seed : Bytes?) : Nil
      token = Licensing::SmartToken.parse?(license_key.strip, nil, verify: false) || raise Refused.new("invalid_license_configuration", "The saved licence cannot be read.")
      deployment = token.claims.deployment_id.to_s
      path = "/v1/licensing/self/disable"
      offset = Time::Span.zero
      followed = false
      loop do
        # The portal takes only JSON on its /v1 POST routes (415 otherwise), an empty body included.
        headers = HTTP::Headers{"Authorization" => "Basic #{Base64.strict_encode("#{deployment}:#{token.secret}")}", "Content-Type" => "application/json"}
        if key = seed
          Licensing::InstallationKey.headers(key, deployment, path, "", Time.utc + offset).each { |name, value| headers[name] = value }
        end
        client = HTTP::Client.new(URI.parse(@portal))
        client.connect_timeout = 5.seconds
        client.read_timeout = 10.seconds
        begin
          response = client.post(path, headers, "")
          return if response.status_code.in?(200..299)
          code = (JSON.parse(response.body)["error"]["code"].as_s rescue "license_service_unavailable")
          portal_time = response.headers["Date"]?.try { |value| HTTP.parse_time(value) }
          if code == "signature_clock_skew"
            # A host clock the portal finds off: follow the portal's clock once, as the heartbeat does.
            if portal_time && !followed
              offset = portal_time - Time.utc
              followed = true
              next
            end
            # Not the credentials: say how far off the clock is (fixing it is what helps; `--force` is not suggested).
            raise Refused.new(code, JoobQConnect.clock_skew_message(portal_time.try { |time| time - Time.utc }), response.status_code)
          end
          message = response.status_code == 401 ? "The portal did not accept this server's credentials (it may be disconnected already)." : (MESSAGES[code]? || "The JoobQ portal refused (#{code}).")
          raise Refused.new(code, message, response.status_code)
        ensure
          client.close
        end
      end
    rescue ex : Refused
      raise ex
    rescue ex : IO::Error | Socket::Error | OpenSSL::Error | URI::Error
      raise Refused.new("license_service_unavailable", "The JoobQ portal could not be reached.")
    end

    # What a `signature_clock_skew` refusal tells the admin: by how much this server's clock is off (*skew*: the
    # portal's time minus this server's, when the portal sent its time).
    def self.clock_skew_message(skew : Time::Span?) : String
      return MESSAGES["signature_clock_skew"] unless skew
      seconds = skew.abs.total_seconds.round.to_i64
      amount = if seconds < 120
                 "#{seconds} second#{seconds == 1 ? "" : "s"}"
               elsif seconds < 7200
                 "#{(seconds / 60.0).round.to_i64} minutes"
               else
                 "#{(seconds / 3600.0).round.to_i64} hours"
               end
      "This server's clock is off by about #{amount} (#{skew.negative? ? "ahead of" : "behind"} the portal's). Fix its time (NTP), then try again."
    end

    # Keeps *key* only when it verifies against the compiled-in keys and was issued for *origin*.
    private def verified(key : String, origin : String, organization_name : String) : Connected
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
      Connected.new(key, settings.organization_id.to_s, settings.smart_token.not_nil!.claims.tier, settings.origin, organization_name[0, Math.min(organization_name.size, 200)])
    rescue ex : Licensing::Failure
      raise Refused.new(ex.code, "The licence could not be verified.")
    end

    private def same_portal?(url : String) : Bool
      target, base = URI.parse(url), URI.parse(@portal)
      target.scheme == base.scheme && target.host == base.host && target.port == base.port
    rescue URI::Error
      false
    end

    MESSAGES = {
      "authorization_pending"        => "Waiting for an admin to approve the code.",
      "slow_down"                    => "Asking too often; waiting longer.",
      "access_denied"                => "The code was denied on the portal.",
      "expired_token"                => "The code expired. Get a new one.",
      "invalid_grant"                => "The code was already used or is unknown. Get a new one.",
      "invalid_enrollment_token"     => "The enrollment token is not valid: it is unknown, expired, revoked, used up, or not for this address.",
      "paid_license_required"        => "Your organization needs an active paid self-hosted licence.",
      "deployment_disabled"          => "The JoobQ team disabled this organization's server at this address. Contact support.",
      "deployment_limit_reached"     => "Your organization has connected as many servers as its licence allows. Disable one on the licensing page.",
      "https_origin_required"        => "The public address must be an https address without a path.",
      "invalid_installation_key"     => "The portal refused this server's installation key.",
      "deployment_already_connected" => "A server is already connected at this address. To replace it with this one, create an enrollment token for this exact address on the licensing page (or connect with a code from the setup page).",
      "installation_key_required"    => "The server at this address signs its check-ins with a key this server does not have. Reconnect from the server that keeps the original data volume, or disable the old server on the licensing page first.",
      "installation_key_mismatch"    => "A server with a different key is running at this address. Reconnect from the server that keeps the original data volume, or disable the old server on the licensing page first.",
      "signature_clock_skew"         => "This server's clock is too far from the portal's. Fix its time (NTP), then try again.",
      "too_many_pending_requests"    => "Too many connect requests from this network. Wait ten minutes.",
      "rate_limited"                 => "The portal asked to slow down. Try again in a minute.",
    }

    # POSTs JSON to the portal; the parsed answer on 2xx, else `Refused` with the portal's error code.
    private def request(path : String, body : String) : JSON::Any
      uri = URI.parse(@portal)
      client = HTTP::Client.new(uri)
      client.connect_timeout = 5.seconds
      client.read_timeout = 10.seconds
      begin
        response = client.post(path, HTTP::Headers{"Content-Type" => "application/json", "Accept" => "application/json"}, body)
        parsed = JSON.parse(response.body.byte_slice(0, 65536)) rescue JSON.parse("{}")
        return parsed if response.status_code.in?(200..299)
        code = parsed["error"]?.try { |error| error["code"]?.try(&.as_s?) || error.as_s? }
        code = "license_service_unavailable" unless code && MESSAGES.has_key?(code)
        code = "slow_down" if code == "rate_limited" && path.ends_with?("/token")
        raise Refused.new(code, MESSAGES[code]? || "The JoobQ portal could not be reached.")
      ensure
        client.close
      end
    rescue ex : Refused
      raise ex
    rescue ex : IO::Error | Socket::Error | OpenSSL::Error | URI::Error
      raise Refused.new("license_service_unavailable", "The JoobQ portal could not be reached.")
    end
  end
end
