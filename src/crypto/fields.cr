require "base64"
require "json"
require "openssl"
require "openssl/cipher"

# Crystal's `OpenSSL::Cipher` can set and read a GCM tag but has no way to feed additional authenticated data; in
# OpenSSL that is an update call with no output buffer.
class OpenSSL::Cipher
  # Binds the data to the ciphertext: it is not stored, but decrypting with different data fails. Call after
  # `key=` and `iv=` and before the first `update`.
  def authenticate(data : Bytes) : Nil
    length = 0
    raise OpenSSL::Cipher::Error.new("EVP_CipherUpdate (AAD)") if LibCrypto.evp_cipherupdate(@ctx, Pointer(UInt8).null, pointerof(length), data, data.size) != 1
  end
end

module JoobQUI
  # Our own namespace for encryption helpers. Code in `JoobQUI` that means the standard library's `Crypto` (bcrypt,
  # constant-time compare) must say `::Crypto`.
  module Crypto
    # Field-level encryption for job arguments, for the job classes that choose to use it.
    #
    # JoobQ stores a job's properties as JSON in Redis (`RedisStore#enqueue`), where anyone with access to Redis,
    # a backup, or the dead-letter set can read them. A property declared with `Fields::Sealed` is written as an
    # AES-256-GCM sealed string instead, and the job reads it back to plain text when a worker loads the job:
    #
    #     struct ChargeJob
    #       include JoobQ::Job
    #       @[JSON::Field(converter: JoobQUI::Crypto::Fields::Sealed.new("ChargeJob", "card_token"))]
    #       property card_token : String
    #     end
    #
    # What this is: confidentiality of those properties at rest in Redis (and in exports, backups and the console,
    # which shows them as `[encrypted]`), and integrity: a sealed value moved to another job class or field, or
    # altered, is refused. What it is not: encryption of jobs in general (only properties you declare), protection
    # while the job runs or in your logs, or hiding how big the value is. Properties other than `String` are not
    # supported; seal a JSON text if you need structure.
    #
    # The key. `JOOBQUI_PAYLOAD_KEY` holds one or more `id:key` entries separated by commas. The key is 32 bytes as
    # 64 hex digits or as base64 (`openssl rand -base64 32`); the id is 1 to 16 of `a-z 0-9 _ -`. The first entry
    # seals; every entry opens. To rotate: put the new key first and keep the old one until no job sealed with it can
    # still be in Redis (queues, retries, the dead-letter set), then drop it. A value sealed with a key that is gone
    # fails to open, so that job fails with `Fields::Error`.
    #
    # The sealed form is `jqe1:<key id>:<base64url of nonce, ciphertext and tag>`, with a fresh random 96 bit nonce
    # per value. The additional authenticated data is the job class and the field, so a value cannot be copied to
    # another field or class. Renaming the class or the field makes existing sealed values unreadable.
    module Fields
      # Begins every sealed value; `JobPayload` uses it to recognise one without any key.
      PREFIX    = "jqe1:"
      ENV_KEY   = "JOOBQUI_PAYLOAD_KEY"
      NONCE_LEN = 12
      TAG_LEN   = 16
      KEY_LEN   = 32
      KEY_ID    = /\A[a-z0-9_-]{1,16}\z/
      # Any sealed value, wherever it appears in text (an error message that quotes a job, say).
      ANYWHERE = /jqe1:[a-z0-9_-]{1,16}:[A-Za-z0-9_-]{16,}/

      class Error < Exception
      end

      # The configured keys, newest (the sealing one) first.
      class Keys
        getter ids : Array(String)

        def initialize(@keys : Hash(String, Bytes), @ids : Array(String))
        end

        def self.parse(text : String?) : Keys
          entries = text.to_s.split(',').map(&.strip).reject(&.empty?)
          raise Error.new("#{ENV_KEY} is not set: sealed fields cannot be written or read") if entries.empty?

          keys = {} of String => Bytes
          ids = [] of String
          entries.each do |entry|
            id, colon, material = entry.partition(':')
            raise Error.new("#{ENV_KEY}: each entry is id:key (the id is 1 to 16 of a-z 0-9 _ -)") if colon.empty? || !KEY_ID.matches?(id)
            raise Error.new("#{ENV_KEY}: key id #{id.inspect} appears twice") if keys.has_key?(id)

            keys[id] = decode(id, material.strip)
            ids << id
          end
          new(keys, ids)
        end

        # The key itself is never put in a message.
        private def self.decode(id : String, material : String) : Bytes
          bytes = if material.size == KEY_LEN * 2 && material.each_char.all?(&.hex?)
                    material.hexbytes
                  else
                    begin
                      Base64.decode(material.tr("-_", "+/"))
                    rescue Base64::Error
                      raise Error.new("#{ENV_KEY}: key #{id.inspect} is neither 64 hex digits nor base64")
                    end
                  end
          raise Error.new("#{ENV_KEY}: key #{id.inspect} must be #{KEY_LEN} bytes (it is #{bytes.size})") unless bytes.size == KEY_LEN

          bytes
        end

        def current_id : String
          ids.first
        end

        def [](id : String) : Bytes?
          @keys[id]?
        end
      end

      @@keys : Keys?

      # The keys from the environment, read on first use (changing the variable needs a restart).
      def self.keys : Keys
        @@keys ||= Keys.parse(ENV[ENV_KEY]?)
      end

      # Replaces the keys, e.g. in a spec; `nil` forgets them so the next use reads the environment again.
      def self.use(text : String?) : Nil
        @@keys = text ? Keys.parse(text) : nil
      end

      def self.sealed?(value : String) : Bool
        value.starts_with?(PREFIX)
      end

      # The additional authenticated data of a field.
      def self.context(job : String, field : String) : Bytes
        "joobqui/payload/v1\0#{job}\0#{field}".to_slice
      end

      def self.seal(plain : String, job : String, field : String, keys : Keys = self.keys) : String
        id = keys.current_id
        nonce = Random::Secure.random_bytes(NONCE_LEN)
        cipher = OpenSSL::Cipher.new("aes-256-gcm")
        cipher.encrypt
        cipher.key = keys[id].not_nil!
        cipher.iv = nonce
        cipher.authenticate(context(job, field))
        body = IO::Memory.new
        body.write(nonce)
        body.write(cipher.update(plain))
        body.write(cipher.final)
        body.write(cipher.gcm_tag)
        "#{PREFIX}#{id}:#{Base64.urlsafe_encode(body.to_slice, padding: false)}"
      end

      # Raises `Error` for a value that is not sealed, was sealed for another class or field, was altered, or was
      # sealed with a key that is not configured.
      def self.open(sealed : String, job : String, field : String, keys : Keys = self.keys) : String
        raise Error.new("#{job}.#{field} is not a sealed value") unless sealed?(sealed)

        id, colon, encoded = sealed[PREFIX.size..].partition(':')
        key = colon == ":" ? keys[id] : nil
        raise Error.new("#{job}.#{field} was sealed with key #{Api.clean(id, 16).inspect}, which is not configured") unless key

        raw = begin
          Base64.decode(encoded.tr("-_", "+/"))
        rescue Base64::Error
          raise Error.new("#{job}.#{field}: the sealed value is damaged")
        end
        raise Error.new("#{job}.#{field}: the sealed value is damaged") if raw.size < NONCE_LEN + TAG_LEN

        cipher = OpenSSL::Cipher.new("aes-256-gcm")
        cipher.decrypt
        cipher.key = key
        cipher.iv = raw[0, NONCE_LEN]
        cipher.authenticate(context(job, field))
        plain = IO::Memory.new
        plain.write(cipher.update(raw[NONCE_LEN, raw.size - NONCE_LEN - TAG_LEN]))
        cipher.gcm_tag = raw[raw.size - TAG_LEN, TAG_LEN]
        plain.write(cipher.final)
        String.new(plain.to_slice)
      rescue OpenSSL::Cipher::Error
        raise Error.new("#{job}.#{field} could not be opened: wrong key, other class or field, or altered")
      end

      # A JSON converter for one property: `converter: Sealed.new("JobClass", "field")`. The strings are spelled out
      # (not taken from the compiler) on purpose: they are part of the stored value's identity and must not change
      # when a class is moved or renamed.
      #
      # By default a value that is not sealed is refused, so a job written before sealing was adopted fails loudly
      # instead of being trusted; `plain: :allow` reads such a value as it is (writing still seals), for the time
      # it takes to drain the old jobs.
      struct Sealed
        def initialize(@job : String, @field : String, @plain : Symbol = :refuse)
        end

        def from_json(pull : JSON::PullParser) : String
          text = pull.read_string
          return text if @plain == :allow && !Fields.sealed?(text)

          Fields.open(text, @job, @field)
        end

        def to_json(value : String, builder : JSON::Builder) : Nil
          builder.string(Fields.seal(value, @job, @field))
        end
      end
    end
  end
end
