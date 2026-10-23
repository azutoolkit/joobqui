require "base64"
require "digest/sha256"
require "openssl/cipher"

module JoobQUI::Api::Notifications
  # Seals the webhook URLs and keys kept in the database (a Slack URL is a password), so a database dump or a backup
  # does not hand them out. AES-256-GCM under a key made from `JOOBQUI_SECRETS_KEY`, or `SESSION_SECRET` when that is
  # not set. Changing the key makes what was sealed unreadable: the channels then need their URLs and keys typed again.
  class SecretBox
    CIPHER = "aes-256-gcm"

    class Unreadable < Exception
    end

    def initialize(material : String)
      raise ArgumentError.new("A key for sealing channel secrets is needed: set JOOBQUI_SECRETS_KEY or SESSION_SECRET") if material.empty?

      @key = Digest::SHA256.digest("joobqui:notification-channels:#{material}")
    end

    def self.from_env : SecretBox
      new(ENV["JOOBQUI_SECRETS_KEY"]?.presence || ENV["SESSION_SECRET"]?.presence || "")
    end

    def seal(plain : String) : String
      iv = Random::Secure.random_bytes(12)
      cipher = OpenSSL::Cipher.new(CIPHER)
      cipher.encrypt
      cipher.key = @key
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

    def open(sealed : String) : String
      raw = Base64.decode(sealed)
      raise Unreadable.new("too short") if raw.size < 28

      cipher = OpenSSL::Cipher.new(CIPHER)
      cipher.decrypt
      cipher.key = @key
      cipher.iv = raw[0, 12]
      cipher.gcm_tag = raw[12, 16]
      plain = IO::Memory.new
      plain.write(cipher.update(raw[28..]))
      plain.write(cipher.final)
      String.new(plain.to_slice)
    rescue ex : Base64::Error | OpenSSL::Cipher::Error
      raise Unreadable.new("The sealed value cannot be read with this key")
    end
  end
end
