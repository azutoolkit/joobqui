require "base64"
require "digest/sha256"
require "openssl/cipher"
require "openssl/pkcs5"

module JoobQUI::Api::Notifications
  # Seals the webhook URLs and keys kept in the database (a Slack URL is a password), so a database dump or a backup
  # does not hand them out. AES-256-GCM under a key stretched (PBKDF2-HMAC-SHA256) from `JOOBQUI_SECRETS_KEY`.
  #
  # Set `JOOBQUI_SECRETS_KEY` to its own long random value. It falls back to `SESSION_SECRET`, but then rotating the
  # session secret (which is routine) would make every stored URL and key unreadable; the channels would then need them
  # typed in again. Each value is bound to where it lives (`"<channel id>:<column>"`): a ciphertext copied to another row
  # or column does not open.
  #
  # Values sealed by the first scheme (SHA-256 of the key, nothing bound) still open; the store seals everything it
  # writes with the current scheme, so a channel is brought up to date the next time it is saved.
  class SecretBox
    CIPHER     = "aes-256-gcm"
    VERSION    = "v2."
    ITERATIONS = 100_000
    SALT       = "joobqui:notification-channels:v2"

    class Unreadable < Exception
    end

    def initialize(material : String)
      raise ArgumentError.new("A key for sealing channel secrets is needed: set JOOBQUI_SECRETS_KEY (or SESSION_SECRET)") if material.empty?

      @key = OpenSSL::PKCS5.pbkdf2_hmac(material, SALT, ITERATIONS, OpenSSL::Algorithm::SHA256, 32)
      @legacy_key = Digest::SHA256.digest("joobqui:notification-channels:#{material}")
    end

    @@warned = Atomic(Int32).new(0)

    def self.from_env : SecretBox
      if key = ENV["JOOBQUI_SECRETS_KEY"]?.presence
        new(key)
      else
        # Said once, however many parts of the application make a box (channels, second factors).
        if @@warned.compare_and_set(0, 1)[1]
          ::Log.for("joobqui.alerts").warn { "JOOBQUI_SECRETS_KEY is not set; channel and two-factor secrets are sealed with SESSION_SECRET, and rotating it will make them unreadable" }
        end
        new(ENV["SESSION_SECRET"]?.presence || "")
      end
    end

    # `aad` says where the value belongs, e.g. `"12:url"`.
    def seal(plain : String, aad : String) : String
      iv = Random::Secure.random_bytes(12)
      cipher = OpenSSL::Cipher.new(CIPHER)
      cipher.encrypt
      cipher.key = @key
      cipher.iv = iv
      body = IO::Memory.new
      body.write(cipher.update("#{aad}\0#{plain}"))
      body.write(cipher.final)
      sealed = IO::Memory.new
      sealed.write(iv)
      sealed.write(cipher.gcm_tag)
      sealed.write(body.to_slice)
      VERSION + Base64.strict_encode(sealed.to_slice)
    end

    def open(sealed : String, aad : String) : String
      if sealed.starts_with?(VERSION)
        text = decrypt(sealed[VERSION.size..], @key)
        prefix = "#{aad}\0"
        raise Unreadable.new("The sealed value belongs somewhere else") unless text.starts_with?(prefix)

        text[prefix.size..]
      else
        decrypt(sealed, @legacy_key) # the first scheme
      end
    end

    private def decrypt(encoded : String, key : Bytes) : String
      raw = Base64.decode(encoded)
      raise Unreadable.new("too short") if raw.size < 28

      cipher = OpenSSL::Cipher.new(CIPHER)
      cipher.decrypt
      cipher.key = key
      cipher.iv = raw[0, 12]
      cipher.gcm_tag = raw[12, 16]
      plain = IO::Memory.new
      plain.write(cipher.update(raw[28..]))
      plain.write(cipher.final)
      String.new(plain.to_slice)
    rescue ex : Base64::Error | OpenSSL::Cipher::Error
      raise Unreadable.new("The sealed value cannot be read with this key")
    end

    # The first scheme, for specs that need old data.
    def seal_legacy(plain : String) : String
      iv = Random::Secure.random_bytes(12)
      cipher = OpenSSL::Cipher.new(CIPHER)
      cipher.encrypt
      cipher.key = @legacy_key
      cipher.iv = iv
      body = IO::Memory.new
      body.write(cipher.update(plain))
      body.write(cipher.final)
      sealed = IO::Memory.new
      sealed.write(iv)
      sealed.write(cipher.gcm_tag)
      sealed.write(body.to_slice)
      Base64.strict_encode(sealed.to_slice)
    end
  end
end
