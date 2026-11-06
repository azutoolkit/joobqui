module JoobQUI::Licensing
  # The trust root for self-hosted licence verification.
  #
  # Licence smart tokens (and the shared-login identity JWTs) are RS256-signed by the control plane's identity key.
  # The self-hosted binary must verify them against a key it already trusts, NOT against anything a customer-settable
  # URL (`JOOBQUI_SAAS_ISSUER`) can serve. So the verification public keys are pinned here: compiled into the binary,
  # with an environment override for rotation/staging only.
  #
  # Resolution order (first non-empty wins):
  #   1. `JOOBQUI_LICENSE_PUBLIC_KEYS`      — JSON object {kid => PEM}
  #   2. `JOOBQUI_LICENSE_PUBLIC_KEYS_FILE` — a file holding the same JSON (Docker/K8s secret)
  #   3. `BAKED`                            — the keys compiled into this binary
  #
  # When none resolve, there is no trust root: every licence token is treated as unverifiable, so licensed routes
  # fail closed (unlicensed). Core, health and the local-identity/login routes keep working regardless.
  module TrustedKeys
    # Compiled-in licence-verification public keys, keyed by `kid`.
    #
    # TODO(workstream-C): embed the production licence public key here, e.g.
    #   BAKED = {"<prod-kid>" => "-----BEGIN PUBLIC KEY-----\n...\n-----END PUBLIC KEY-----\n"}
    # The matching Ed25519/RSA private key stays in the control plane (`JOOBQUI_AUTH_SIGNING_KEY`, `JOOBQUI_AUTH_KEY_ID`);
    # only the public half is ever baked here. Until it is embedded, a production deployment MUST supply the keys through
    # `JOOBQUI_LICENSE_PUBLIC_KEYS`/`_FILE`, otherwise the licensed gate fails closed (see `boot_problems`).
    BAKED = {} of String => String

    MAX_KEYS = 16

    # The verification key ring, or nil when no trust root is configured.
    def self.resolve(env = ENV) : Hash(String, String)?
      if override = from_env(env)
        return override
      end
      BAKED.empty? ? nil : BAKED.dup
    end

    # Reads and validates the environment override, or nil when it is absent.
    def self.from_env(env = ENV) : Hash(String, String)?
      # An empty value or empty _FILE is treated as unset, not as a real (and then unreadable) path.
      value, file = env["JOOBQUI_LICENSE_PUBLIC_KEYS"]?.try(&.strip.presence), env["JOOBQUI_LICENSE_PUBLIC_KEYS_FILE"]?.try(&.strip.presence)
      raise Failure.new(503, "ambiguous_license_public_keys") if value && file
      text = if file
               begin
                 File.read(file).strip
               rescue IO::Error
                 raise Failure.new(503, "unreadable_license_public_keys")
               end
             else
               value
             end
      return nil if text.nil? || text.empty?

      keys = begin
        Hash(String, String).from_json(text)
      rescue JSON::ParseException
        raise Failure.new(503, "invalid_license_public_keys")
      end
      validate!(keys)
      keys
    end

    def self.validate!(keys : Hash(String, String)) : Nil
      raise Failure.new(503, "invalid_license_public_keys") unless (1..MAX_KEYS).includes?(keys.size)
      keys.each do |kid, pem|
        raise Failure.new(503, "invalid_license_public_keys") unless /\A[A-Za-z0-9_.-]{1,64}\z/.matches?(kid)
        begin
          jwk = Authly::JWKS::PublicKey.parse(pem).to_jwk("RS256")
          raise Failure.new(503, "invalid_license_public_keys") unless Base64.decode(jwk["n"]).size >= 256
        rescue ex : Failure
          raise ex
        rescue
          raise Failure.new(503, "invalid_license_public_keys")
        end
      end
    end

    # Whether this environment must have a trust root. Production without one is a fail-closed misconfiguration:
    # it still boots so operators can sign in, but every licensed route refuses.
    def self.required?(env = ENV) : Bool
      env["CRYSTAL_ENV"]?.try(&.strip.downcase) == "production"
    end
  end
end
