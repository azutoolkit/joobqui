require "base64"
require "digest/sha256"
require "openssl"
require "random/secure"

module JoobQUI::Licensing
  # Seals the licence key an enrollment code hands out under a key derived from the code itself, so the stored row
  # (which keeps only the code's hash) reveals nothing without the code.
  module EnrollmentSeal
    def self.seal(plain : String, code : String) : String
      cipher = OpenSSL::Cipher.new("aes-256-gcm")
      cipher.encrypt
      cipher.key = key(code)
      iv = Random::Secure.random_bytes(12)
      cipher.iv = iv
      buffer = IO::Memory.new
      buffer.write(cipher.update(plain))
      buffer.write(cipher.final)
      "v1.#{Base64.strict_encode(iv)}.#{Base64.strict_encode(cipher.gcm_tag)}.#{Base64.strict_encode(buffer.to_slice)}"
    end

    def self.open(sealed : String, code : String) : String?
      parts = sealed.split('.')
      return nil unless parts.size == 4 && parts[0] == "v1"
      cipher = OpenSSL::Cipher.new("aes-256-gcm")
      cipher.decrypt
      cipher.key = key(code)
      cipher.iv = Base64.decode(parts[1])
      cipher.gcm_tag = Base64.decode(parts[2])
      buffer = IO::Memory.new
      buffer.write(cipher.update(Base64.decode(parts[3])))
      buffer.write(cipher.final)
      buffer.to_s
    rescue OpenSSL::Error | Base64::Error | ArgumentError
      nil
    end

    private def self.key(code : String) : Bytes
      Digest::SHA256.digest("joobqui-enrollment-v1:#{code}")
    end
  end
end
