module JoobQUI::Licensing
  # The trust root for self-hosted licence verification.
  #
  # Licence smart tokens (and the shared-login identity JWTs) are RS256-signed by the control plane's identity key.
  # One key pair serves every customer: licences differ by their claims (organization, deployment, tier, expiry), and
  # revocation works through the check-in and expiry. The binary verifies them against the public half compiled in
  # here, never against anything the deployment can supply: a customer who could choose the trust root could sign a
  # licence of their own.
  #
  # Resolution order (first non-empty wins):
  #   1. `JOOBQUI_LICENSE_PUBLIC_KEYS`      — JSON object {kid => PEM}  } development, test and CI builds only
  #   2. `JOOBQUI_LICENSE_PUBLIC_KEYS_FILE` — the same JSON in a file   } (OVERRIDE_ALLOWED): ignored by a release build
  #   3. `BAKED`                            — the keys compiled into this binary
  #
  # When none resolve, there is no trust root: every licence token is treated as unverifiable, so licensed routes
  # fail closed (unlicensed). Core, health and the local-identity/login routes keep working regardless.
  module TrustedKeys
    # Compiled-in licence-verification public keys, keyed by `kid`.
    #
    # `identity-v2` is the public half of the portal's identity key: the key `app.joobq.io` signs licences with
    # (`JOOBQUI_AUTH_KEY_ID` in render.yaml, `spec/licensing_hardening_spec.cr` keeps the two in step). The private half
    # stays on the portal (`JOOBQUI_AUTH_SIGNING_KEY_FILE`); only public keys belong here.
    #
    # To rotate: add the new key here beside the old one and ship an image, switch the portal to the new id, and remove
    # the old entry once no licence signed with it can still be valid. A release build with no entry here can verify no
    # licence at all, and its image cannot be built (`joobqui-selfhosted version` then says `"license_keys":"none"`).
    BAKED = {
      "identity-v2" => "-----BEGIN PUBLIC KEY-----\nMIIBojANBgkqhkiG9w0BAQEFAAOCAY8AMIIBigKCAYEAo78OUQTG7Ztl4kv3KstY\nhtSBnY5SAlmh0KKZlGd2z3cuquYq1MZYIypfzOzO8mmMtRzri8imbt6bqly/wOjK\nhxF8eWZBbBWMFqdVA1ATp+AOl+7i77C+uFptxUVBZWMjXsDWTjVMWsPqARq0Xkkh\n+FC06E6UTQ3xhujjtIsGVm1SfV0NgOuNjsD8pt0CNdmKgKe2AASrtajeXfb8nnkh\noVWwb952eAkIsCqYAx2SUdb0aKFLufB/5zAX/Pl8XBCNX0gQekdbYShoE7j60e+w\n+KMzshQ7X2pHsd6gNpS6cKf1hhuUaH55G4dj+XK+KsjDHY5x0VUIf2Ghycqze4Vj\nxIE/NitFp1udlAV8bumwvYcRWXhUdI/SRh0CaG8gEGZ4irY27q/zEKaHI7RmDmBJ\nKN7bSQNl5hyEzxn+pbpgwhcF6K9hotQ8MfIFz1S/u/W1ykPLqQC5GFC5MicwrQF/\nAP1KadKHauOajY+oYFUxqo8CdArT6fSHrdeZ7VJjN+Y1AgMBAAE=\n-----END PUBLIC KEY-----\n",
    }

    MAX_KEYS = 16

    # Whether this binary reads the environment override: a `--release` build (the shipped image) does not, unless it
    # was also built with `-Ddev_bypass` (local benchmarks), which is never shipped.
    OVERRIDE_ALLOWED = {{ !flag?(:release) || flag?(:dev_bypass) }}

    ENV_NAMES = {"JOOBQUI_LICENSE_PUBLIC_KEYS", "JOOBQUI_LICENSE_PUBLIC_KEYS_FILE"}

    # The verification key ring, or nil when no trust root is configured.
    def self.resolve(env = ENV, override_allowed : Bool = OVERRIDE_ALLOWED) : Hash(String, String)?
      if override_allowed && (override = from_env(env))
        return override
      end
      BAKED.empty? ? nil : BAKED.dup
    end

    # Whether the deployment sets an override this build ignores (worth a start-up warning).
    def self.ignored_override?(env = ENV, override_allowed : Bool = OVERRIDE_ALLOWED) : Bool
      !override_allowed && ENV_NAMES.any? { |name| env[name]?.try(&.strip.presence) }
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
