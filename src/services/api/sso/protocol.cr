require "./config"
require "./jose"
require "./provider"

module JoobQUI::Api::Sso
  # How an attempt ended when it did not sign anyone in. `reason` is one of a fixed set of words (never text from the
  # provider), safe for the audit log and for the address the browser is sent back to; `email` is who the provider said
  # it was, when that was learned from a token whose signature held.
  class Refusal < Exception
    getter reason : String
    getter email : String?

    def initialize(@reason : String, @email : String? = nil)
      super(@reason)
    end
  end

  # Shared protocol validation for the central and compatibility adapters.
  class Protocol
    def initialize(@config : Config, @provider : Provider, @egress : Notifications::Egress, @clock : -> Time = -> { Time.utc }); end

    # The claims of the ID token the provider gave for this code, after its signature, issuer, audience, times, nonce and
    # `at_hash` were checked.
    def identity(code : String, verifier : String, nonce : String) : Identity
      tokens = exchange(code, verifier)
      id_token = tokens["id_token"]?.try(&.as_s?) || raise Refusal.new("exchange")
      token = begin
        Jose::Token.parse(id_token)
      rescue ex : Rejected
        raise Refusal.new(ex.reason)
      end
      key = provider_call { @provider.key(token.kid, token.alg) } || raise Refusal.new("signature")
      raise Refusal.new("signature") unless key.verify(token.signing_input, token.signature)

      expected = Expected.new(@config.issuer, @config.client_id, nonce, @config.groups_claim, tokens["access_token"]?.try(&.as_s?))
      begin
        IdToken.validate(token, expected, @clock.call)
      rescue ex : Rejected
        raise Refusal.new(ex.reason, verified_email(token))
      end
    end

    # The email of a token whose signature held, for the audit row of a refusal; never from one that was not checked.
    private def verified_email(token : Jose::Token) : String?
      token.claims["email"]?.try(&.as_s?).try { |email| Api.clean(email, 254) }
    end

    private def exchange(code : String, verifier : String) : Hash(String, JSON::Any)
      meta = provider_call { @provider.metadata }
      form = URI::Params.build do |params|
        params.add "grant_type", "authorization_code"
        params.add "code", code
        params.add "redirect_uri", @config.redirect_uri
        params.add "code_verifier", verifier
        params.add "client_id", @config.client_id if post_auth?(meta)
        params.add "client_secret", @config.client_secret if post_auth?(meta)
      end
      headers = HTTP::Headers{"Accept" => "application/json"}
      headers["Authorization"] = "Basic " + Base64.strict_encode("#{URI.encode_www_form(@config.client_id)}:#{URI.encode_www_form(@config.client_secret)}") unless post_auth?(meta)
      reply = begin
        @egress.post_form(meta.token_endpoint, form, headers)
      rescue Notifications::Refused | Notifications::DeliveryFailed
        raise Refusal.new("provider")
      end
      raise Refusal.new("exchange") unless reply.status == 200

      body = JSON.parse(reply.body).as_h? || raise Refusal.new("exchange")
      raise Refusal.new("exchange") unless body["token_type"]?.try(&.as_s?).try(&.downcase) == "bearer"

      body
    rescue JSON::ParseException
      raise Refusal.new("exchange")
    end

    # Basic authentication is what the provider must accept; the secret goes in the body only if it offers no Basic.
    private def post_auth?(meta : Metadata) : Bool
      methods = meta.token_auth_methods
      !methods.empty? && !methods.includes?("client_secret_basic") && methods.includes?("client_secret_post")
    end

    private def provider_call(& : -> T) : T forall T
      yield
    rescue Unavailable
      raise Refusal.new("provider")
    end
  end
end
