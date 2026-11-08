require "base64"
require "digest/sha256"
require "random/secure"
require "./pro_crypto"

module JoobQUI::Licensing
  # The headers of a signed check-in, as the portal received them (see `InstallationKey`).
  record CheckinSignature, timestamp : String, nonce : String, signature : String, path : String, body : String do
    def inspect(io : IO) : Nil
      io << "CheckinSignature([redacted])"
    end
  end

  # A self-hosted installation's own Ed25519 key pair. The server makes it when it connects (device code or enrollment
  # token), keeps the private seed in its encrypted bootstrap file and sends the public key; the portal stores it with
  # the deployment, and from then on every check-in (heartbeat, self-disable) must be signed with it as well as carry
  # the deployment secret. A secret that leaked on its own (a log, Redis or a backup of it, an environment dump) then
  # no longer checks in anywhere else.
  #
  # What it does not do: a full copy of the data volume copies the seed with the secret, so a cloned volume still checks
  # in. Detecting copies is the job of the concurrent-instance signals, not of this key.
  module InstallationKey
    HEADER_TIMESTAMP = "X-JoobQ-Timestamp"
    HEADER_NONCE     = "X-JoobQ-Nonce"
    HEADER_SIGNATURE = "X-JoobQ-Signature"
    # How far a check-in's timestamp may be from the portal's clock; nonces are kept at least this long.
    WINDOW = 5.minutes

    def self.generate_seed : Bytes
      Random::Secure.random_bytes(Ed25519::PRIVATE_KEY_SIZE)
    end

    # The public key for *seed*, base64 (32 bytes).
    def self.public_key(seed : Bytes) : String
      Base64.strict_encode(Ed25519.public_key_for(seed))
    end

    # The public key a server sent, in its canonical form; nil when it is not a 32-byte base64 key.
    def self.normalize_public_key(value : String?) : String?
      text = value.try(&.strip.presence) || return nil
      return nil if text.bytesize > 64
      bytes = Base64.decode(text)
      bytes.size == Ed25519::PUBLIC_KEY_SIZE ? Base64.strict_encode(bytes) : nil
    rescue Base64::Error
      nil
    end

    def self.message(deployment_id : String, path : String, timestamp : String, nonce : String, body : String) : Bytes
      "joobq-checkin-v1\n#{deployment_id}\n#{path}\n#{timestamp}\n#{nonce}\n#{Digest::SHA256.hexdigest(body)}".to_slice
    end

    # The three headers for a request to *path* with *body*, signed with *seed* at *now*.
    def self.headers(seed : Bytes, deployment_id : String, path : String, body : String, now : Time = Time.utc) : Hash(String, String)
      timestamp = now.to_unix.to_s
      nonce = Random::Secure.hex(16)
      signature = Ed25519.sign(seed, message(deployment_id, path, timestamp, nonce, body))
      {HEADER_TIMESTAMP => timestamp, HEADER_NONCE => nonce, HEADER_SIGNATURE => Base64.strict_encode(signature)}
    end

    # Why *signature* does not prove the holder of *public_key* sent this check-in to *path* now, or nil when it does.
    # *path* is the route the portal is answering (a signature made for another route does not count). The nonce is
    # checked for replay by the caller (it needs storage).
    def self.refusal(public_key : String, deployment_id : String, path : String, signature : CheckinSignature?, now : Time = Time.utc) : String?
      sig = signature || return "signature_required"
      return "signature_required" if sig.signature.empty? || sig.timestamp.empty? || sig.nonce.empty?
      return "signature_invalid" unless /\A[0-9a-f]{16,64}\z/.matches?(sig.nonce)
      at = sig.timestamp.to_i64? || return "signature_invalid"
      return "signature_clock_skew" if (now.to_unix - at).abs > WINDOW.total_seconds
      key = Base64.decode(public_key)
      raw = Base64.decode(sig.signature)
      valid = Ed25519.verify(key, message(deployment_id, path, sig.timestamp, sig.nonce, sig.body), raw)
      valid ? nil : "signature_invalid"
    rescue Base64::Error
      "signature_invalid"
    end
  end
end
