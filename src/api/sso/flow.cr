require "base64"
require "crypto/subtle"
require "digest/sha256"
require "http/headers"
require "json"
require "random/secure"
require "uri"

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

  # A person the provider vouched for, and how they came to have this account. `after` is set when the role changed: an instant
  # (unix ms) taken after the account's sessions were ended, which the new session must start later than.
  record SignedIn, person : Person, how : String, role_from : Role?, after : Int64? = nil

  # The authorization-code flow with PKCE (RFC 7636, S256) against one provider.
  #
  # `start` makes a state, a nonce and a code verifier, keeps them in Redis for ten minutes under the hash of the state,
  # and says where to send the browser, with a value for the cookie that binds the flow to that browser. `finish` takes
  # the state off Redis (it works once: a replayed callback finds nothing), checks the cookie, swaps the code for tokens,
  # checks the ID token, and then decides which account this is.
  class Flow
    STATE_PREFIX = "joobqui:oidc:state:"
    STATE_TTL    = 600
    COOKIE       = "joobqui.oidc"
    # Reads the value and removes it in one step, so two callbacks with one state cannot both get it. An empty text means
    # there was none (the client library cannot read a nil from a script).
    TAKE = "local v = redis.call('GET', KEYS[1]); if not v then return '' end; redis.call('DEL', KEYS[1]); return v"

    record Started, url : String, binding : String

    def initialize(@config : Config, @provider : Provider, @egress : Notifications::Egress, @accounts : Accounts,
                   @redis : -> ::Redis::PooledClient, @clock : -> Time = -> { Time.utc })
    end

    getter config : Config

    def start : Started
      meta = provider_call { @provider.metadata }
      state = Random::Secure.urlsafe_base64(32)
      nonce = Random::Secure.urlsafe_base64(32)
      verifier = Random::Secure.urlsafe_base64(48)
      binding = Random::Secure.hex(32)
      @redis.call.set(key(state), {nonce: nonce, verifier: verifier, binding: sha(binding)}.to_json, ex: STATE_TTL)

      query = URI::Params.build do |params|
        params.add "response_type", "code"
        params.add "client_id", @config.client_id
        params.add "redirect_uri", @config.redirect_uri
        params.add "scope", @config.scopes
        params.add "state", state
        params.add "nonce", nonce
        params.add "code_challenge", Jose.encode(Digest::SHA256.digest(verifier))
        params.add "code_challenge_method", "S256"
      end
      separator = meta.authorization_endpoint.includes?('?') ? '&' : '?'
      Started.new("#{meta.authorization_endpoint}#{separator}#{query}", binding)
    end

    # Completes a sign-in, or raises `Refusal`. Provider trouble is `Refusal("provider")`; a Redis or database failure
    # is raised as it is, for the caller to report as unavailable.
    def finish(code : String?, state : String?, error : String?, binding : String?) : SignedIn
      stored = take(state) || raise Refusal.new("state")
      raise Refusal.new("binding") unless binding && same?(sha(binding), stored["binding"].as_s)
      raise Refusal.new("idp_error") if error
      code = code.presence || raise Refusal.new("request")

      identity = verified_identity(code, stored["verifier"].as_s, stored["nonce"].as_s)
      raise Refusal.new("domain", identity.email) unless @config.domain_allowed?(identity.email)

      # No groups claim at all says nothing about the person, so it never changes a role; with one, it must map to a role.
      groups = identity.groups
      role = groups ? (@config.role_map.role_for(groups) || raise Refusal.new("unmapped", identity.email)) : nil
      person, how, after = account_for(identity, role)
      raise Refusal.new("inactive", identity.email) unless person.active

      before = person.role
      # A role an admin set by hand is not the provider's to change.
      if role && before != role && !person.role_locked
        begin
          @accounts.change_role(person.id, role)
        rescue Directory::LastAdmin
          raise Refusal.new("last_admin", identity.email)
        end
        person = person.copy_with(role: role)
        # The change ended the account's sessions at an instant before this one; the session made next starts after this one.
        after = Time.utc.to_unix_ms
      end
      SignedIn.new(person, how, person.role == before ? nil : before, after)
    end

    private def take(state : String?) : JSON::Any?
      return unless state && state.bytesize <= 200

      raw = @redis.call.eval(TAKE, [key(state)], [] of String)
      raw.is_a?(String) && !raw.empty? ? JSON.parse(raw) : nil
    end

    # The claims of the ID token the provider gave for this code, after its signature, issuer, audience, times, nonce and
    # `at_hash` were checked.
    private def verified_identity(code : String, verifier : String, nonce : String) : Identity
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

    # The account for this subject. A person seen for the first time may be matched to an account by their verified email,
    # only when `JOOBQUI_OIDC_LINK_BY_EMAIL` is on and the account has no subject yet, or get a new account when
    # `JOOBQUI_OIDC_AUTO_CREATE` is on.
    # The third value is an instant (unix ms) taken after the account's sessions were ended, when linking ended them.
    private def account_for(identity : Identity, role : Role?) : {Person, String, Int64?}
      if found = @accounts.by_subject(@config.issuer, identity.subject)
        return {found, "subject", nil}
      end

      if existing = @accounts.by_email(identity.email)
        # The email is taken by an account that is not this subject's. Tying them together on the strength of the email
        # alone lets whoever controls that address at the provider take over the account, so it is a choice (off by
        # default), and never when the account already belongs to another subject.
        raise Refusal.new("email_exists", identity.email) unless @config.link_by_email? && existing.subject.nil?
        raise Refusal.new("inactive", identity.email) unless existing.active
        # An address nobody confirmed may have been typed by someone else when the account was made.
        raise Refusal.new("email_exists", identity.email) unless existing.email_verified
        raise Refusal.new("email_exists", identity.email) unless @accounts.link_existing(existing.id, @config.issuer, identity.subject)

        return {existing.copy_with(subject: identity.subject, issuer: @config.issuer), "linked", Time.utc.to_unix_ms}
      end

      raise Refusal.new("no_account", identity.email) unless @config.auto_create?
      # A new account needs a role: the groups' one, or the fallback when the token carries no groups.
      role ||= @config.role_map.fallback || raise Refusal.new("unmapped", identity.email)

      created = begin
        @accounts.create(identity.email, Flow.username_for(identity), role, @config.issuer, identity.subject)
      rescue Accounts::EmailTaken
        raise Refusal.new("email_exists", identity.email)
      end
      {created, "created", nil}
    end

    # A user name made of letters, digits and underscores, 3 to 30 of them.
    def self.username_for(identity : Identity) : String
      base = (identity.name.presence || identity.email.partition('@').first).gsub(/[^A-Za-z0-9_]+/, "_").strip('_')
      base = "user" if base.empty?
      base += "_" * (3 - base.size) if base.size < 3
      base[0, 30]
    end

    private def provider_call(& : -> T) : T forall T
      yield
    rescue Unavailable
      raise Refusal.new("provider")
    end

    private def key(state : String) : String
      "#{STATE_PREFIX}#{sha(state)}"
    end

    private def sha(text : String) : String
      Digest::SHA256.hexdigest(text)
    end

    private def same?(given : String, wanted : String) : Bool
      given.bytesize == wanted.bytesize && ::Crypto::Subtle.constant_time_compare(given, wanted)
    end
  end
end
