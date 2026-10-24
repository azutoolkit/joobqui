# TEST ONLY. The private keys below were generated for these specs and sign nothing but the fake identity provider's tokens.
# They are public by design (they are in the repository), so nothing that trusts one of them is secure: never copy them into
# a configuration, a fixture for a real provider, or an example.
require "http/server"
require "./support"

# Test-only OpenSSL calls for signing: the application only ever verifies.
lib LibCrypto
  fun spec_bio_mem = BIO_new_mem_buf(buf : Void*, len : Int32) : Bio*
  fun spec_pem_key = PEM_read_bio_PrivateKey(bio : Bio*, x : Void**, cb : Void*, u : Void*) : Void*
  fun spec_sign_init = EVP_DigestSignInit(ctx : EVP_MD_CTX, pctx : Void**, type : EVP_MD, e : Void*, pkey : Void*) : Int32
  fun spec_sign = EVP_DigestSign(ctx : EVP_MD_CTX, sig : UInt8*, siglen : LibC::SizeT*, tbs : UInt8*, tbslen : LibC::SizeT) : Int32
end

# A fake identity provider on a random local port: discovery, keys and the token endpoint, with keys made for the specs
# (not secrets: they sign nothing real), so the whole sign-in is exercised without the network.
module SsoSpec
  include JoobQUI::Api

  CLIENT_ID     = "joobqui-client"
  CLIENT_SECRET = "s3cret value/with+chars"

  RSA1 = <<-PEM
    -----BEGIN PRIVATE KEY-----
    MIIEvAIBADANBgkqhkiG9w0BAQEFAASCBKYwggSiAgEAAoIBAQDZbJscg/n2bBMi
    ZiOImd2Pb1VLCAECCWLU3N3Msw5RNDCY+WMAPO5i5bC1n4fFlzpyhbWesRsa80H6
    zExyiYEFCuCouC/ISig9JSFa+YhMLJNAxuOdQxV1Py2OcyHW8S5v2FZUtpuamc3v
    H4QXVi5bbkANwVRXgDe28uSUmnPAUO3mT9BtzOV14KTmnY4YJ3C44fM8ZcTQlPkN
    OVl96a4LP2aT/87eAKJaKvi/iI5p4t9Po2GbWTEIec2FL/JDyOFLPjGS/HsNt3xB
    N65op7roZYQ8X6F2D0QfL4N18bkozKU0nfSMtWienxLqTGd4FkKNvnXQuvrJ9u4J
    JREhZmGHAgMBAAECgf8FPMMqbK4YwYG0fRazXlbNSGFFmBZuIMvAqjwC3Pf7UhvZ
    k32kWSi6OSOIkc8zc0Z1Jm4O5IqX8O7Qm8XmUb70is6JQeaPbI82Py65LPRGNsyq
    mB/jfzovw4CAGJs4EkHhb9SkixbfIn/+F+7r9lInjFWpVH7eR2MQL8mnIBFUZeiZ
    2shMzt9/lU44kDNEv+OAIsh0V/fq/B2O/F481INP0/JQ1lTEGIq5IbjhfBpbDkYr
    5wt6zxBSqxXzysWf+GGZPRlQv6r3RJystJfxA1JKtQJkcNoOTHuANGfWBD3QKBBR
    wefzUVOTJZEl3FmI0EJ7KRABtEjYb4Z6x0p8lrUCgYEA/lNbCbiQFg9hy6PEOqFI
    MlcJzmQSWGKJRgHYuUyDvrzfPWZUWHq4fpUZ/N6nKKBh6QcEwPeZnml8CCBu8Ey5
    eJXreVeamHvwVBf2lEk7Pb5Q+1/42enrgN+IAMLty92sX844s6LJKpZRc8S6uH8m
    CgBbZwwQgKALyf7Jvwi1mkMCgYEA2tsOX2xKYdAYSSyeU4bK4PkKpI3hALUs6Jh4
    bWdwSkclAJ5uA2ZQHXHAOaDv6PNY+q/9bi1IJV4Bj/Q0PMN923j+aeDYM5tcI5+I
    /0SEK1Jo5ZlH41xgcZ+rZVVhk3/Lb+pb5UF/4aGhrpdFrGfIVdXktM5ZMultC+IR
    0Xeh0W0CgYBEycrv4CmordRnvg3PRdw/MWeHmW2U1mIGu20hAV8I8hD3jHv3yomo
    Qy/aQ2a3CFozKyDQCKhWPnW7xPn8qOPph7M/CMDZyXwBYtHg3cXWN2mz9Atc9XYr
    T0p72j1zTKvY5fBUNg1vJWU2iNlwGYPyZJJUVuEHyUInCnEK6JIl/QKBgQCMC5rx
    4ujiGHhB8uRJjLqsJZDy5bsyab0YBeEiGQvY7Be4gqjhUgo4HT8lYV/D0FyC5jUk
    2KMPDk2voVQAAhS6aX1boT6YH3VhckgHGP/+fNiU+3Xt/oHUk5jo2i77ZM54ih5N
    4JEFgBlnEHPMNAkVLC8Sp+yaUJawAPTn9ka9LQKBgQD8HMQ83ZiqRsnGOZ0XAhGI
    wMUW3mdVGuWTM5Q0wBl0ZR7bcDycgeGCxiTC67quWsxF32K5OqZvrp81FYXXiXcn
    xs1KBQO1Fup7o4Bkl8IsuPryrgzPp05W1LL4ry3aNxE19CtRW0K7m//OkokXp1MI
    y9OMC6y3x5yONljqvSYe1Q==
    -----END PRIVATE KEY-----
    PEM

  RSA2 = <<-PEM
    -----BEGIN PRIVATE KEY-----
    MIIEvQIBADANBgkqhkiG9w0BAQEFAASCBKcwggSjAgEAAoIBAQD7t7utE2399EeK
    mJvofG692VUdVNSQtpl0cR3CSy0C4yTY8iBkMdrfMuFOAzU1XdJWmHn3iRYboIif
    IdDhNRMlygaBqWs03uxz6xIH7cJRX/W8rZW0f+OQlh79JEI+qgjqhrENdBj30L91
    jQWclG7+tn/UH4k/dVI0jVHfyg60s+y4kEtXcqOqnhN9qB43XXwCk4JdjE9vWKy/
    RIeJiEhCkY2Ve94fOXIv/GfYi3Dxk3DazJ0nho1FD3GzsaWnowYHsNzLUKXVHxuf
    TfVUSGgKmA7JHINCYVEFmojgYKqEMqNxENueAEFkyzL3SG4d/93r+XIHfIssw8iX
    fFOtYF41AgMBAAECggEAM5eag2RmmHUPjsQtvG54ojff3qWq9cg/VqLypwaSgLN+
    s2qZIgAn7LR4gm1c5AXJXU9ePFKgMeRq7DbZobcnqAiq4buQSiNg0nd9WBuuxtAE
    xXnMo9TMly91xYu/eimOr0cRFgFUNsLV4ymW21t/DnzoYVlfX57TzQqkG9rFvdp0
    27hVPs/hBbP6ElD1L2bMsA0f9X61FgavzwYf6qG/d7VSXZ25HnANO/Cx2hkWySZt
    rJdpQsCN4BH065JAwHpXZ82E9Z7m6hGn2qIXKN7Q44tjhCid8TBB0y6bQz07PMIM
    aVrwGKri1gs2Mt/cP4KPUM9dHwyPJnYp7p3/AauAYQKBgQD/7CZtRY5jCSkjDov3
    GDQWNZy2k1c9jMlncnmqfbd5uWMzKxqmBj4h4Jf0zmhEzclEqDJwS2rX4Nzp9L7e
    cs19sxbPfaB4WULhr3qGheg3sxnEGamcIxqlY4NM5glRo+3gj7McdownYm7QwQNV
    FhpFmjuiyjEvFydBK5CgkJlkMQKBgQD7y0HCkOmZ+WawG1kv1YLpnrG1rhVsDf9s
    EenJX4ahUixl903onLCmVGfzVY1R0Dv5C4CrJ95KeONo/D71FbDu8mfRpgG8nxQd
    uaATJW8uyBpvUu2RwSJOmfkm4iMoFk2GWmh1VuiuTYaVYbsrvS7A4LQZxLWYnPAo
    nGWQt/ftRQKBgEfHJvvsz0OtlREVCmKSMkGsZbi7WHOV4gMWk1MjEWudeFook7/O
    7mw3/saVgZ8SjImqFwNx05Sap7sifsoLLuE7coFdfb1jY6PCwL2sHvZIUEi03eJB
    4j5Sy8esmR6BuL0L8LNh+Gsva183U0Tw/wtYd7NvvB22A7d+jYDLLYpxAoGBAJEV
    /q9hFundFrmVGKACdGuvQJECXV+k9S/NZpvdSlM8aU7b4G2PlA5Tho5lFog058nK
    Qfrdfy4EWG1PI+vO8uPMk9vuvwNz2oCCTGWb5WPcc7b/3tpkoiMOf81S8pUPvN4U
    zCoIyQxeqZT7+oDqgr0q/Tv35/enPo74B2ILT3XNAoGAT9TdgcGcxZRNy7PDJI/I
    57jebgjXzAruwk5copUMBrTWTW3osoI8OloHC2SifuZWR7d/cjTWtkxa3sAuUGUO
    jpUnnG6IXJAOlWGpEEj8IS019Gmky74/NdKABSQCkovqXVdeMHy/WSs0y7xCzXO6
    Yn3RQ/Dgm2ps1n8p9aBib1I=
    -----END PRIVATE KEY-----
    PEM

  EC1 = <<-PEM
    -----BEGIN PRIVATE KEY-----
    MIGHAgEAMBMGByqGSM49AgEGCCqGSM49AwEHBG0wawIBAQQgL2KLb6ND78GslDZq
    4tEW/BBP6d3gXZz+vgBgY8VH6iihRANCAAShjxpWsMo9xS46awlSKitbdsAFprJl
    DIlPv2Ouhq6C9LQhiM4CIgaMIbdxYqpVsYDyEnnjLbwKOYoiNQ1pI+cP
    -----END PRIVATE KEY-----
    PEM

  # The public halves, as a provider publishes them.
  JWKS = {
    rsa1: %({"kty":"RSA","use":"sig","alg":"RS256","n":"2WybHIP59mwTImYjiJndj29VSwgBAgli1NzdzLMOUTQwmPljADzuYuWwtZ-HxZc6coW1nrEbGvNB-sxMcomBBQrgqLgvyEooPSUhWvmITCyTQMbjnUMVdT8tjnMh1vEub9hWVLabmpnN7x-EF1YuW25ADcFUV4A3tvLklJpzwFDt5k_QbczldeCk5p2OGCdwuOHzPGXE0JT5DTlZfemuCz9mk__O3gCiWir4v4iOaeLfT6Nhm1kxCHnNhS_yQ8jhSz4xkvx7Dbd8QTeuaKe66GWEPF-hdg9EHy-DdfG5KMylNJ30jLVonp8S6kxneBZCjb510Lr6yfbuCSURIWZhhw","e":"AQAB"}),
    rsa2: %({"kty":"RSA","use":"sig","alg":"RS256","n":"-7e7rRNt_fRHipib6HxuvdlVHVTUkLaZdHEdwkstAuMk2PIgZDHa3zLhTgM1NV3SVph594kWG6CInyHQ4TUTJcoGgalrNN7sc-sSB-3CUV_1vK2VtH_jkJYe_SRCPqoI6oaxDXQY99C_dY0FnJRu_rZ_1B-JP3VSNI1R38oOtLPsuJBLV3Kjqp4TfageN118ApOCXYxPb1isv0SHiYhIQpGNlXveHzlyL_xn2Itw8ZNw2sydJ4aNRQ9xs7Glp6MGB7Dcy1Cl1R8bn031VEhoCpgOyRyDQmFRBZqI4GCqhDKjcRDbngBBZMsy90huHf_d6_lyB3yLLMPIl3xTrWBeNQ","e":"AQAB"}),
    ec1:  %({"kty":"EC","use":"sig","alg":"ES256","crv":"P-256","x":"oY8aVrDKPcUuOmsJUiorW3bABaayZQyJT79jroaugvQ","y":"tCGIzgIiBowht3FiqlWxgPISeeMtvAo5iiI1DWkj5w8"}),
  }

  def self.jwk(key : Symbol, kid : String) : JSON::Any
    parsed = JSON.parse(JWKS[key]).as_h
    parsed["kid"] = JSON::Any.new(kid)
    JSON::Any.new(parsed)
  end

  def self.pem(key : Symbol) : String
    {rsa1: RSA1, rsa2: RSA2, ec1: EC1}[key]
  end

  # SHA-256 signature of `input` by the private key; ES256 comes back as r and s (64 bytes), as JOSE writes it.
  def self.sign(key : Symbol, input : String) : Bytes
    pem = pem(key)
    bio = LibCrypto.spec_bio_mem(pem.to_unsafe, pem.bytesize)
    pkey = LibCrypto.spec_pem_key(bio, nil, nil, nil)
    raise "spec key unreadable" if pkey.null?

    context = LibCrypto.evp_md_ctx_new
    raise "sign init" unless LibCrypto.spec_sign_init(context, nil, LibCrypto.evp_sha256, nil, pkey) == 1
    size = LibC::SizeT.new(0)
    LibCrypto.spec_sign(context, Pointer(UInt8).null, pointerof(size), input.to_unsafe, input.bytesize)
    buffer = Bytes.new(size)
    raise "sign" unless LibCrypto.spec_sign(context, buffer.to_unsafe, pointerof(size), input.to_unsafe, input.bytesize) == 1
    LibCrypto.evp_md_ctx_free(context)
    LibCrypto.jose_pkey_free(pkey)
    signature = buffer[0, size]
    key == :ec1 ? der_to_raw(signature) : signature
  end

  # SEQUENCE { INTEGER r, INTEGER s } to 32 + 32 bytes.
  private def self.der_to_raw(der : Bytes) : Bytes
    offset = 2
    offset += 1 if der[1] & 0x80 != 0
    parts = [] of Bytes
    2.times do
      length = der[offset + 1].to_i
      value = der[offset + 2, length]
      while value.size > 32 && value[0] == 0
        value = value[1..]
      end
      parts << (Bytes.new(32 - value.size, 0_u8) + value)
      offset += 2 + length
    end
    parts[0] + parts[1]
  end

  def self.b64(bytes : Bytes) : String
    Base64.urlsafe_encode(bytes, padding: false)
  end

  def self.b64(text : String) : String
    b64(text.to_slice)
  end

  # A compact token. `header` and `claims` are written as given; `signed_by` signs it (nil: an empty signature).
  def self.token(claims : Hash(String, JSON::Any), alg : String = "RS256", kid : String? = "k1", signed_by : Symbol? = :rsa1, header : Hash(String, JSON::Any) = {} of String => JSON::Any) : String
    head = {"alg" => JSON::Any.new(alg), "typ" => JSON::Any.new("JWT")}
    head["kid"] = JSON::Any.new(kid) if kid
    input = "#{b64(head.merge(header).to_json)}.#{b64(claims.to_json)}"
    signature = signed_by ? sign(signed_by, input) : Bytes.empty
    "#{input}.#{b64(signature)}"
  end

  def self.json(value) : JSON::Any
    JSON.parse(value.to_json)
  end

  class Idp
    record Pending, nonce : String, challenge : String, claims : Hash(String, JSON::Any?), redirect_uri : String

    getter issuer : String = ""
    getter hits = Hash(String, Int32).new(0)
    # What the last token request carried.
    getter token_form = URI::Params.new
    getter token_authorization : String? = nil
    # Knobs
    property key : Symbol = :rsa1
    property alg : String = "RS256"
    property kid : String? = "k1"
    property listed = {"k1" => :rsa1}
    property token_status = 200
    property token_body : String? = nil
    property discovery_issuer : String? = nil
    property access_token = "access-token-value"
    property auth_methods : Array(String)? = nil
    # The key set cannot be fetched (the rest of the provider works).
    property jwks_down = false
    @server : HTTP::Server
    @codes = {} of String => Pending

    def initialize
      @server = HTTP::Server.new { |context| handle(context) }
      address = @server.bind_tcp("127.0.0.1", 0)
      @issuer = "http://127.0.0.1:#{address.port}"
      spawn { @server.listen }
      Fiber.yield
    end

    def stop : Nil
      @server.close
    end

    # The person signs in at the provider: the browser was sent to `location` (the start's redirect), and comes back with a
    # code. `claims` overrides what the ID token says (a nil value removes the claim).
    def authorize(location : String, claims = {} of String => JSON::Any?) : {code: String, state: String}
      params = URI.parse(location).query_params
      code = Random::Secure.hex(16)
      merged = {
        "sub" => SsoSpec.json("sub-ada"), "email" => SsoSpec.json("ada@corp.example"), "email_verified" => SsoSpec.json(true),
        "preferred_username" => SsoSpec.json("ada"), "groups" => SsoSpec.json(["staff"]),
      } of String => JSON::Any?
      claims.each { |name, value| merged[name] = value }
      @codes[code] = Pending.new(params["nonce"], params["code_challenge"], merged, params["redirect_uri"])
      {code: code, state: params["state"]}
    end

    private def handle(context : HTTP::Server::Context) : Nil
      path = context.request.path
      @hits[path] += 1
      case path
      when "/.well-known/openid-configuration"
        document = {
          issuer: @discovery_issuer || @issuer, authorization_endpoint: "#{@issuer}/authorize", token_endpoint: "#{@issuer}/token", jwks_uri: "#{@issuer}/jwks",
          response_types_supported: ["code"], id_token_signing_alg_values_supported: ["RS256", "ES256"],
        }
        document = document.merge({token_endpoint_auth_methods_supported: @auth_methods}) if @auth_methods
        reply(context, 200, document.to_json)
      when "/jwks"
        return reply(context, 503, "{}") if @jwks_down

        reply(context, 200, {keys: @listed.map { |kid, key| SsoSpec.jwk(key, kid) }}.to_json)
      when "/token"
        token(context)
      else
        reply(context, 404, "{}")
      end
    end

    private def token(context : HTTP::Server::Context) : Nil
      form = URI::Params.parse(context.request.body.try(&.gets_to_end) || "")
      @token_form = form
      @token_authorization = context.request.headers["Authorization"]?
      return reply(context, @token_status, @token_body || %({"error":"invalid_grant"})) unless @token_status == 200 && @token_body.nil?

      pending = @codes.delete(form["code"]?) # a code works once
      return reply(context, 400, %({"error":"invalid_grant"})) unless pending

      verifier = form["code_verifier"]? || ""
      challenge = Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false)
      return reply(context, 400, %({"error":"invalid_grant","error_description":"PKCE"})) unless challenge == pending.challenge && form["redirect_uri"]? == pending.redirect_uri

      basic = "Basic " + Base64.strict_encode("#{URI.encode_www_form(CLIENT_ID)}:#{URI.encode_www_form(CLIENT_SECRET)}")
      posted = form["client_secret"]? == CLIENT_SECRET && form["client_id"]? == CLIENT_ID
      return reply(context, 401, %({"error":"invalid_client"})) unless context.request.headers["Authorization"]? == basic || posted

      now = Time.utc.to_unix
      claims = {
        "iss" => SsoSpec.json(@issuer), "aud" => SsoSpec.json(CLIENT_ID), "iat" => SsoSpec.json(now), "exp" => SsoSpec.json(now + 300),
        "nonce" => SsoSpec.json(pending.nonce),
      } of String => JSON::Any?
      pending.claims.each { |name, value| claims[name] = value }
      body = claims.compact
      id_token = SsoSpec.token(body, alg: @alg, kid: @kid, signed_by: @alg == "none" ? nil : @key)
      reply(context, 200, {access_token: @access_token, token_type: "Bearer", expires_in: 300, id_token: id_token}.to_json)
    end

    private def reply(context : HTTP::Server::Context, status : Int32, body : String) : Nil
      context.response.status_code = status
      context.response.content_type = "application/json"
      context.response.print(body)
    end
  end
end
