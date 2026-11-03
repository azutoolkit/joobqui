require "authly"
require "openssl"
require "uri"

module JoobQUI::Identity
  class Settings
    getter mode : String
    getter? issue : Bool
    getter issuer : String
    getter key_id : String
    getter signing_key : String
    getter public_keys : Hash(String, String)

    @@default : Settings?
    @@current : Settings?
    @@lock = Mutex.new

    def self.default : Settings
      @@lock.synchronize do
        @@default ||= begin
          key = OpenSSL::PKey::RSA.new(2048)
          new({
            "JOOBQUI_AUTH_MODE"        => "authly",
            "JOOBQUI_AUTH_ISSUER"      => "https://identity.joobqui.internal",
            "JOOBQUI_AUTH_KEY_ID"      => "default",
            "JOOBQUI_AUTH_SIGNING_KEY" => key.to_pem,
            "JOOBQUI_AUTH_PUBLIC_KEYS" => {"default" => key.public_key.to_pem}.to_json,
          }, track_current: false)
        end
      end
    end

    def self.current_or_default : Settings
      @@lock.synchronize { @@current } || default
    end

    def self.secret(env, name : String) : String
      value, file = env[name]?, env["#{name}_FILE"]?
      raise ArgumentError.new("Set either #{name} or #{name}_FILE") if value && file
      (file ? File.read(file).strip : value.to_s).presence || raise ArgumentError.new("Missing #{name}")
    rescue IO::Error
      raise ArgumentError.new("Cannot read #{name}_FILE")
    end

    def self.enabled?(env = ENV) : Bool
      mode = env["JOOBQUI_AUTH_MODE"]? || (env.has_key?("JOOBQUI_AUTH_ISSUER") ? "authly" : "legacy")
      raise ArgumentError.new("JOOBQUI_AUTH_MODE must be authly") unless %w[legacy dual authly].includes?(mode)
      mode != "legacy"
    end

    def initialize(env = ENV, signing : Bool = true, *, track_current : Bool = true)
      @mode = env["JOOBQUI_AUTH_MODE"]? || "authly"
      raise ArgumentError.new("Legacy authentication mode is retired; use authly") if @mode == "legacy"
      flag = env["JOOBQUI_AUTH_ISSUE"]? || "true"
      raise ArgumentError.new("JOOBQUI_AUTH_ISSUE must be true or false") unless %w[true false].includes?(flag)
      @issue = flag == "true"
      @issuer = env["JOOBQUI_AUTH_ISSUER"]? || raise ArgumentError.new("Missing JOOBQUI_AUTH_ISSUER")
      uri = URI.parse(@issuer)
      raise ArgumentError.new("Auth issuer must be an HTTPS origin") unless uri.scheme == "https" && uri.host && uri.user.nil? && uri.password.nil? && uri.query.nil? && uri.fragment.nil? && {"", "/"}.includes?(uri.path)
      @issuer = @issuer.rstrip('/')
      @key_id = env["JOOBQUI_AUTH_KEY_ID"]? || ""
      @signing_key = signing ? Settings.secret(env, "JOOBQUI_AUTH_SIGNING_KEY") : ""
      @public_keys = Hash(String, String).from_json(Settings.secret(env, "JOOBQUI_AUTH_PUBLIC_KEYS"))
      raise ArgumentError.new("Invalid Authly verification key ring") unless (1..8).includes?(@public_keys.size) && @public_keys.keys.all? { |id| /\A[a-zA-Z0-9_-]{1,64}\z/.matches?(id) }
      @public_keys.each_value do |pem|
        jwk = Authly::JWKS::PublicKey.parse(pem).to_jwk("RS256")
        raise ArgumentError.new("Identity RSA keys must be at least 2048 bits") unless Base64.decode(jwk["n"]).size >= 256
      end
      if signing
        public = @public_keys[@key_id]? || raise ArgumentError.new("Active signing key is not in verification key ring")
        proof = JWT.encode({"exp" => (Time.utc + 1.minute).to_unix}, @signing_key, JWT::Algorithm::RS256)
        JWT.decode(proof, public, JWT::Algorithm::RS256)
      end
      @@lock.synchronize { @@current = self } if track_current && signing
    end

    def configure(config : Authly::Configuration) : Nil
      @@lock.synchronize { @@current = self } unless @signing_key.empty?
      config.issuer = @issuer
      config.base_url = @issuer
      config.secret_key = @signing_key
      config.public_key = @public_keys[@key_id]? || @public_keys.values.first
      config.signing_key_id = @key_id.presence
      config.verification_keys = @public_keys.dup
      config.algorithm = JWT::Algorithm::RS256
      config.token_strategy = :jwt
      config.code_ttl = 60.seconds
      config.access_ttl = 1.hour
      config.enforce_pkce = true
      config.enforce_pkce_s256 = true
      config.issue_refresh_tokens = false
      config.allow_dynamic_registration = false
      config.grant_types = %w[authorization_code client_credentials]
    end
  end
end
