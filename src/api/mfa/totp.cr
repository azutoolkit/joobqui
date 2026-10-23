require "crypto/subtle"
require "openssl/hmac"
require "random/secure"
require "uri"

module JoobQUI::Api::Mfa
  # RFC 4648 base32, without padding: the form authenticator apps take a secret in.
  module Base32
    ALPHABET = "ABCDEFGHIJKLMNOPQRSTUVWXYZ234567"

    def self.encode(bytes : Bytes) : String
      String.build do |io|
        buffer = 0_u32
        bits = 0
        bytes.each do |byte|
          buffer = (buffer << 8) | byte
          bits += 8
          while bits >= 5
            io << ALPHABET[((buffer >> (bits - 5)) & 31).to_i]
            bits -= 5
          end
          buffer &= (1_u32 << bits) - 1
        end
        io << ALPHABET[((buffer << (5 - bits)) & 31).to_i] if bits > 0
      end
    end

    # nil when the text holds anything that is not base32 (spaces, hyphens, `=` and case are ignored).
    def self.decode(text : String) : Bytes?
      out = IO::Memory.new
      buffer = 0_u32
      bits = 0
      text.each_char do |char|
        next if char == ' ' || char == '-' || char == '='

        value = ALPHABET.index(char.upcase) || return
        buffer = (buffer << 5) | value.to_u32
        bits += 5
        if bits >= 8
          out.write_byte(((buffer >> (bits - 8)) & 0xff).to_u8)
          bits -= 8
        end
        buffer &= (1_u32 << bits) - 1
      end
      out.to_slice
    end
  end

  # Time-based one-time passwords (RFC 6238) with HMAC-SHA-1, which is what every authenticator app speaks: six digits,
  # a new one every 30 seconds. A code is accepted a step early or late (`WINDOW`), for clocks that are a little off.
  module Totp
    PERIOD       = 30
    DIGITS       =  6
    WINDOW       =  1
    SECRET_BYTES = 20

    def self.generate_secret : String
      Base32.encode(Random::Secure.random_bytes(SECRET_BYTES))
    end

    def self.step(at : Time) : Int64
      at.to_unix // PERIOD
    end

    # RFC 4226's HOTP for this counter value (`digits` is 6 for sign-in; the RFC 6238 test vectors use 8).
    def self.code(secret : Bytes, step : Int64, digits : Int32 = DIGITS) : String
      message = Bytes.new(8)
      8.times { |index| message[7 - index] = ((step >> (index * 8)) & 0xff).to_u8 }
      hash = OpenSSL::HMAC.digest(:sha1, secret, message)
      offset = hash[19] & 0x0f
      binary = ((hash[offset].to_u32 & 0x7f) << 24) | (hash[offset + 1].to_u32 << 16) | (hash[offset + 2].to_u32 << 8) | hash[offset + 3].to_u32
      (binary % (10_u32 ** digits)).to_s.rjust(digits, '0')
    end

    # The step whose code is `given`, within `WINDOW` of now, or nil. Every candidate is compared, in constant time, so how
    # long it takes says nothing about how close a guess was.
    def self.match(secret : String, given : String, now : Time = Time.utc) : Int64?
      key = Base32.decode(secret) || return
      given = given.delete(' ')
      return unless given.size == DIGITS && given.each_char.all?(&.ascii_number?)

      current = step(now)
      found = nil.as(Int64?)
      (-WINDOW..WINDOW).each do |offset|
        candidate = current + offset
        found = candidate if ::Crypto::Subtle.constant_time_compare(code(key, candidate), given)
      end
      found
    end

    # The address an authenticator app reads (as a QR code, or typed in). `label` is the account.
    def self.uri(issuer : String, label : String, secret : String) : String
      # Spaces are %20, not +: authenticator apps do not all read a plus as a space.
      query = {"secret" => secret, "issuer" => issuer, "algorithm" => "SHA1", "digits" => DIGITS.to_s, "period" => PERIOD.to_s}
        .map { |name, value| "#{name}=#{URI.encode_www_form(value, space_to_plus: false)}" }.join('&')
      "otpauth://totp/#{URI.encode_path_segment(issuer)}:#{URI.encode_path_segment(label)}?#{query}"
    end
  end
end
