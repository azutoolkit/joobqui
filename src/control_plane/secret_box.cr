require "openssl/cipher"
require "base64"
require "random/secure"
require "./tenancy"

module JoobQUI::ControlPlane
  class SecretBox
    class Invalid < Exception; end

    @keys = {} of String => Bytes
    @active = ""

    # Ordered id:base64-encoded-32-byte-key entries; first encrypts, all decrypt.
    def initialize(material : String)
      @keys = {} of String => Bytes
      material.split(',').each do |entry|
        id, _, encoded = entry.partition(':')
        raise Invalid.new("Invalid encryption key ring") unless /\A[a-zA-Z0-9_-]{1,32}\z/.matches?(id) && !@keys.has_key?(id)
        key = Base64.decode(encoded)
        raise Invalid.new("Encryption keys must contain 32 bytes") unless key.size == 32
        @keys[id] = key
      end
      @active = @keys.keys.first
    rescue ArgumentError | IndexError | Base64::Error
      raise Invalid.new("Invalid encryption key ring")
    end

    def seal(plain : String, scope : JoobQPro::Tenancy::Scope) : String
      cipher = OpenSSL::Cipher.new("aes-256-gcm")
      cipher.encrypt
      cipher.key = @keys[@active]
      iv = Random::Secure.random_bytes(12)
      cipher.iv = iv
      encrypted = IO::Memory.new
      encrypted.write(cipher.update("#{binding(scope)}\0#{plain}"))
      encrypted.write(cipher.final)
      "v1.#{@active}.#{Base64.strict_encode(iv)}.#{Base64.strict_encode(cipher.gcm_tag)}.#{Base64.strict_encode(encrypted.to_slice)}"
    end

    def open(sealed : String, scope : JoobQPro::Tenancy::Scope) : String
      parts = sealed.split('.')
      raise Invalid.new("Unreadable credentials") unless parts.size == 5 && parts[0] == "v1"
      key = @keys[parts[1]]? || raise Invalid.new("Unreadable credentials")
      iv, tag = Base64.decode(parts[2]), Base64.decode(parts[3])
      raise Invalid.new("Unreadable credentials") unless iv.size == 12 && tag.size == 16
      cipher = OpenSSL::Cipher.new("aes-256-gcm")
      cipher.decrypt
      cipher.key = key
      cipher.iv = iv
      cipher.gcm_tag = tag
      plain = IO::Memory.new
      plain.write(cipher.update(Base64.decode(parts[4])))
      plain.write(cipher.final)
      text = plain.to_s
      prefix = "#{binding(scope)}\0"
      raise Invalid.new("Unreadable credentials") unless text.starts_with?(prefix)
      text[prefix.bytesize..]
    rescue ex : OpenSSL::Error | ArgumentError | Base64::Error
      raise Invalid.new("Unreadable credentials")
    end

    private def binding(scope) : String
      "joobqui:redis:v1:#{scope.organization_id}:#{scope.environment_id}"
    end
  end
end
