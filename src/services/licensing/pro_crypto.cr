require "openssl"
require "base64"

# The OpenSSL EVP calls Ed25519 signing and verification need. This module is the ONLY place joobqui signs or
# verifies Pro license tokens, so the control plane can mint them and self-hosted can verify them without depending
# on the joobq-pro shard (which, before 0.3.0, carries no reusable signer). This mirrors joobq-pro's
# `src/license/ed25519.cr` verifier and adds the signing half the portal needs.
#
# These extend `LibCrypto` with uniquely-named aliases for the raw-key and one-shot sign funs the stdlib/openssl_ext
# bindings lack. `EVP_PKEY_free`, `EVP_MD_CTX_new`/`_free` and the verify funs (`jose_verify_init`/`jose_verify`,
# `jose_clear_errors`) are already bound by `LibCrypto`/`src/services/api/sso/jose.cr` and are reused to avoid a
# duplicate C-symbol binding with a different signature.
lib LibCrypto
  NID_ED25519 = 1087

  fun pro_new_raw_public_key = EVP_PKEY_new_raw_public_key(type : LibC::Int, engine : Void*, key : UInt8*, keylen : LibC::SizeT) : EvpPKey*
  fun pro_new_raw_private_key = EVP_PKEY_new_raw_private_key(type : LibC::Int, engine : Void*, key : UInt8*, keylen : LibC::SizeT) : EvpPKey*
  # Signatures must match any other binding of the same C symbol in the program (e.g. spec/api/sso_support.cr's
  # `spec_sign_init`/`spec_sign`): Crystal allows several aliases of one `fun` only when their signatures are identical.
  fun pro_sign_init = EVP_DigestSignInit(ctx : EVP_MD_CTX, pctx : Void**, type : EVP_MD, e : Void*, pkey : EvpPKey*) : Int32
  fun pro_sign = EVP_DigestSign(ctx : EVP_MD_CTX, sig : UInt8*, siglen : LibC::SizeT*, tbs : UInt8*, tbslen : LibC::SizeT) : Int32
  fun pro_get_raw_public_key = EVP_PKEY_get_raw_public_key(pkey : EvpPKey*, pub : UInt8*, len : LibC::SizeT*) : LibC::Int
end

module JoobQUI::Licensing
  # Ed25519 (RFC 8032) through OpenSSL: signing (control plane) and verification (self-hosted).
  module Ed25519
    PUBLIC_KEY_SIZE  = 32
    PRIVATE_KEY_SIZE = 32
    SIGNATURE_SIZE   = 64

    # The fixed PKCS#8 (RFC 8410) prefix of a 32-byte Ed25519 private key: SEQUENCE / version 0 / Ed25519 OID /
    # OCTET STRING wrapping the seed. The last 32 bytes are the raw seed.
    PKCS8_PREFIX = Bytes[0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x04, 0x22, 0x04, 0x20]
    # The SubjectPublicKeyInfo (RFC 8410) prefix of a 32-byte Ed25519 public key.
    SPKI_PREFIX = Bytes[0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00]

    class KeyError < Exception
    end

    # Extracts the raw 32-byte seed from an Ed25519 PKCS#8 PEM (`-----BEGIN PRIVATE KEY-----`). Raises `KeyError`
    # for anything that is not exactly such a key.
    def self.private_key_seed(pem : String) : Bytes
      der = pem_body(pem, "PRIVATE KEY")
      raise KeyError.new("not an Ed25519 PKCS#8 private key") unless der.size == PKCS8_PREFIX.size + PRIVATE_KEY_SIZE
      raise KeyError.new("not an Ed25519 PKCS#8 private key") unless der[0, PKCS8_PREFIX.size] == PKCS8_PREFIX
      der[PKCS8_PREFIX.size, PRIVATE_KEY_SIZE].dup
    end

    # Derives the raw 32-byte public key for an Ed25519 private seed. Raises `KeyError` on any OpenSSL failure.
    def self.public_key_for(seed : Bytes) : Bytes
      raise KeyError.new("bad private key size") unless seed.size == PRIVATE_KEY_SIZE
      pkey = LibCrypto.pro_new_raw_private_key(LibCrypto::NID_ED25519, nil, seed, seed.size)
      raise KeyError.new("OpenSSL rejected the private key") if pkey.null?
      begin
        pub = Bytes.new(PUBLIC_KEY_SIZE)
        len = LibC::SizeT.new(PUBLIC_KEY_SIZE)
        raise KeyError.new("EVP_PKEY_get_raw_public_key failed") unless LibCrypto.pro_get_raw_public_key(pkey, pub, pointerof(len)) == 1
        raise KeyError.new("unexpected public key size") unless len == PUBLIC_KEY_SIZE
        pub
      ensure
        LibCrypto.evp_pkey_free(pkey)
      end
    end

    # Decodes a public key given either raw base64url (32 bytes) or an SPKI PEM.
    def self.public_key_bytes(value : String) : Bytes
      text = value.strip
      if text.includes?("BEGIN PUBLIC KEY")
        der = pem_body(text, "PUBLIC KEY")
        raise KeyError.new("not an Ed25519 public key") unless der.size == SPKI_PREFIX.size + PUBLIC_KEY_SIZE && der[0, SPKI_PREFIX.size] == SPKI_PREFIX
        return der[SPKI_PREFIX.size, PUBLIC_KEY_SIZE].dup
      end
      bytes = Base64.decode(text)
      raise KeyError.new("public key is not 32 bytes") unless bytes.size == PUBLIC_KEY_SIZE
      bytes
    rescue Base64::Error
      raise KeyError.new("public key is not base64")
    end

    # Ed25519 signature of `message` using the raw 32-byte `seed`. Raises `KeyError` on any OpenSSL failure.
    def self.sign(seed : Bytes, message : Bytes) : Bytes
      raise KeyError.new("bad private key size") unless seed.size == PRIVATE_KEY_SIZE
      pkey = LibCrypto.pro_new_raw_private_key(LibCrypto::NID_ED25519, nil, seed, seed.size)
      raise KeyError.new("OpenSSL rejected the private key") if pkey.null?
      begin
        ctx = LibCrypto.evp_md_ctx_new
        raise KeyError.new("OpenSSL context allocation failed") if ctx.null?
        begin
          # Ed25519 signs without a separate digest: the digest type must be NULL.
          raise KeyError.new("EVP_DigestSignInit failed") unless LibCrypto.pro_sign_init(ctx, nil, Pointer(Void).null.as(LibCrypto::EVP_MD), nil, pkey) == 1
          siglen = LibC::SizeT.new(0)
          raise KeyError.new("EVP_DigestSign sizing failed") unless LibCrypto.pro_sign(ctx, nil, pointerof(siglen), message, message.size) == 1
          raise KeyError.new("unexpected signature size") unless siglen == SIGNATURE_SIZE
          sig = Bytes.new(siglen)
          raise KeyError.new("EVP_DigestSign failed") unless LibCrypto.pro_sign(ctx, sig, pointerof(siglen), message, message.size) == 1
          sig[0, siglen.to_i].dup
        ensure
          LibCrypto.evp_md_ctx_free(ctx)
        end
      ensure
        LibCrypto.evp_pkey_free(pkey)
      end
    end

    # True only when `signature` is a valid Ed25519 signature of `message` by `public_key`. Any other outcome is
    # false (a failed verification clears OpenSSL's per-thread error queue so a later call does not see it).
    def self.verify(public_key : Bytes, message : Bytes, signature : Bytes) : Bool
      return false unless public_key.size == PUBLIC_KEY_SIZE && signature.size == SIGNATURE_SIZE
      pkey = LibCrypto.pro_new_raw_public_key(LibCrypto::NID_ED25519, nil, public_key, public_key.size)
      return failed if pkey.null?
      begin
        ctx = LibCrypto.evp_md_ctx_new
        return failed if ctx.null?
        begin
          # Ed25519 verifies without a separate digest: the digest type must be NULL. Reuse the JOSE-bound funs.
          return failed unless LibCrypto.jose_verify_init(ctx, nil, Pointer(Void).null.as(LibCrypto::EVP_MD), nil, pkey) == 1
          return true if LibCrypto.jose_verify(ctx, signature, signature.size, message, message.size) == 1
          failed
        ensure
          LibCrypto.evp_md_ctx_free(ctx)
        end
      ensure
        LibCrypto.evp_pkey_free(pkey)
      end
    end

    private def self.failed : Bool
      LibCrypto.jose_clear_errors
      false
    end

    private def self.pem_body(pem : String, label : String) : Bytes
      marker_begin = "-----BEGIN #{label}-----"
      marker_end = "-----END #{label}-----"
      from = pem.index(marker_begin) || raise KeyError.new("missing #{marker_begin}")
      to = pem.index(marker_end, from) || raise KeyError.new("missing #{marker_end}")
      body = pem[(from + marker_begin.size)...to].gsub(/\s+/, "")
      Base64.decode(body)
    rescue Base64::Error
      raise KeyError.new("PEM body is not base64")
    end
  end
end
