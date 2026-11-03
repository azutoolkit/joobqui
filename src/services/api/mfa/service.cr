require "crypto/subtle"
require "digest/sha256"
require "random/secure"

module JoobQUI::Api::Mfa
  # The second factor wrong, and why the caller should not try again.
  class WrongCode < Azu::Response::AuthenticationError
    include ClientMessage

    def initialize(message : String = "That code is not right.")
      super(message, code: "mfa_code_invalid", www_authenticate: nil)
    end
  end

  # The challenge a password sign-in was given has expired, was used, or was given too many wrong codes.
  class ChallengeInvalid < Azu::Response::AuthenticationError
    include ClientMessage

    def initialize
      super("This sign-in has expired. Enter your password again.", code: "mfa_challenge_invalid", www_authenticate: nil)
    end
  end

  # The answer to a password that was right but needs a second factor: a 401 whose `details` carry the challenge.
  class Required < Azu::Response::AuthenticationError
    include ClientMessage

    def initialize(challenge : String, expires_in : Int32)
      super("Enter the code from your authenticator app, or a recovery code.", code: "mfa_required", www_authenticate: nil,
        details: JSON.parse({challenge: challenge, expires_in: expires_in}.to_json))
    end
  end

  # Enrolment is refused where the secrets would be sealed with a key that routine rotation breaks.
  class SecretsKeyRequired < Azu::Response::ServiceUnavailable
    include ClientMessage

    def initialize
      super("Two-factor authentication needs JOOBQUI_SECRETS_KEY to be set before it can be turned on. Ask whoever runs the server.", code: "secrets_key_required")
    end
  end

  # What an account's second factor looks like to the console.
  @[JSON::Serializable::Options(emit_nulls: true)]
  record Status, enabled : Bool, recovery_codes : Int32, required : Bool, pending_setup : Bool do
    include JSON::Serializable
  end

  # The secret and address to put into an authenticator app, shown once.
  record Setup, secret : String, uri : String do
    include JSON::Serializable
  end

  # How a code was accepted: `totp`, or `recovery` (which uses up one of the ten).
  record Verified, how : String, recovery_left : Int32?

  # Enrolling, checking and removing the second factor, and the short-lived challenge between a right password and the
  # code. Secrets are sealed with `SecretBox` and bound to the account; recovery codes are kept as hashes only.
  #
  # Guessing is limited three ways: a challenge takes 5 tries, an account 10 tries in 15 minutes (whatever route the
  # guesses come by), and a client 30 tries in 5 minutes. An accepted TOTP step is recorded, so the same code cannot be
  # used twice, and a recovery code works once.
  class Service
    CODES         =  10
    CHALLENGE_TTL = 300
    PREFIX        = "joobqui:mfa:challenge:"
    ISSUER        = "JoobQ Console"
    SEPARATOR     = "-"

    getter store : Store

    def initialize(@store : Store, @box : Notifications::SecretBox, @redis : -> ::Redis::PooledClient,
                   @required : -> Array(Role) = -> { Service.required_from_env },
                   @end_sessions : Int64 -> Bool = ->(_id : Int64) { true },
                   @changed : Int64 -> Nil = ->(_id : Int64) { nil },
                   @clock : -> Time = -> { Time.utc },
                   @challenge_throttle : LoginThrottle = LoginThrottle.shared("mfa-challenge", 5, 5.minutes),
                   @account_throttle : LoginThrottle = LoginThrottle.shared("mfa-account", 10, 15.minutes),
                   @client_throttle : LoginThrottle = LoginThrottle.shared("mfa-client", 30, 5.minutes),
                   @key_missing : -> Bool = -> { Service.production_without_key? })
    end

    # `JOOBQUI_MFA_REQUIRED_ROLES`, e.g. `admin` or `admin,operator`: accounts with these roles must enrol at their first
    # sign-in. A name that is not a role stops the start: a typo must not quietly switch the requirement off.
    def self.required_from_env(value : String? = ENV["JOOBQUI_MFA_REQUIRED_ROLES"]?) : Array(Role)
      (value || "").split(',').map(&.strip).reject(&.empty?).map do |name|
        Role.from_wire?(name) || raise ArgumentError.new("JOOBQUI_MFA_REQUIRED_ROLES: #{Api.clean(name, 40).inspect} is not a role (viewer, operator or admin)")
      end.uniq
    end

    def required?(role : Role) : Bool
      @required.call.includes?(role)
    end

    def enabled?(account_id : Int64) : Bool
      @store.state(account_id).try(&.enabled) || false
    end

    def status(account_id : Int64, role : Role) : Status
      state = @store.state(account_id)
      Status.new(state.try(&.enabled) || false, @store.recovery_hashes(account_id).size, required?(role), !!(state && !state.enabled && state.secret))
    end

    # A fresh secret for the account to put into an app. It is kept (sealed) but does nothing until `enable` proves the app
    # shows the right codes; asking again replaces it. Refused for an account that already has the factor on.
    def setup(account_id : Int64, label : String) : Setup
      raise SecretsKeyRequired.new if @key_missing.call
      secret = Totp.generate_secret
      raise Conflict.new("Two-factor authentication is already on; turn it off first.") unless @store.start_setup(account_id, seal(account_id, secret))

      Setup.new(secret, Totp.uri(ISSUER, label, secret))
    end

    # Turns the factor on if `code` is right for the secret from `setup`; answers the recovery codes, this one time.
    def enable(account_id : Int64, code : String) : Array(String)
      state = @store.state(account_id)
      sealed = state.try(&.secret)
      raise Invalid.new("Start by asking for a secret.") if state.nil? || state.enabled || sealed.nil?

      guard(account_id)
      step = Totp.match(open(account_id, sealed), code, @clock.call) || raise WrongCode.new
      codes = Service.new_codes
      raise Conflict.new("Two-factor authentication was changed meanwhile; try again.") unless @store.enable(account_id, sealed, step, codes.map { |text| Service.hash_code(account_id, text) })

      @account_throttle.succeeded(account_key(account_id))
      @changed.call(account_id)
      codes
    end

    # Checks a TOTP code or a recovery code for an account that has the factor on. `WrongCode` when it is neither,
    # `TooManyRequests` when the account (or client) has tried too often.
    def verify(account_id : Int64, code : String) : Verified
      state = @store.state(account_id)
      raise WrongCode.new("Two-factor authentication is not on for this account.") unless state && state.enabled && state.secret

      guard(account_id)
      given = code.strip
      verified = if given.delete(' ').matches?(/\A\d{6}\z/)
                   step = Totp.match(open(account_id, state.secret.not_nil!), given, @clock.call)
                   step && @store.claim_step(account_id, step) ? Verified.new("totp", nil) : nil
                 else
                   recovery(account_id, given)
                 end
      raise WrongCode.new unless verified

      @account_throttle.succeeded(account_key(account_id))
      verified
    end

    # Turns the factor off after a right code (the caller has checked the password).
    def disable(account_id : Int64, code : String) : Nil
      verify(account_id, code)
      @store.disable(account_id)
      @changed.call(account_id)
    end

    # New recovery codes, replacing the old ones, after a right code.
    def regenerate(account_id : Int64, code : String) : Array(String)
      verify(account_id, code)
      codes = Service.new_codes
      raise Conflict.new("Two-factor authentication was turned off meanwhile.") unless @store.replace_recovery(account_id, codes.map { |text| Service.hash_code(account_id, text) })

      codes
    end

    # An admin's reset: the factor goes, and so do the account's sessions and the tokens it made, so a session or token
    # opened by someone who should not have had the account does not outlive it (`end_sessions` is the common security
    # reset). False when that could not be done in full.
    def reset(account_id : Int64) : {Bool, Bool}
      removed = @store.disable(account_id)
      @changed.call(account_id)
      {removed, removed ? @end_sessions.call(account_id) : true}
    end

    # The challenge handed out after a right password: random, kept under its hash for five minutes, good once.
    def open_challenge(account_id : Int64) : String
      id = Random::Secure.urlsafe_base64(32)
      @redis.call.set(challenge_key(id), account_id.to_s, ex: CHALLENGE_TTL)
      id
    end

    # Finishes the second step of a sign-in: the account whose challenge this is and how its code was accepted.
    # The challenge is used up by the success (if two requests with one challenge both had a right code, one is refused).
    def complete(challenge : String, code : String, client : String) : {Int64, Verified}
      raise ChallengeInvalid.new unless challenge.bytesize <= 100

      if wait = @client_throttle.attempt(Api.client_network(client))
        raise TooManyRequests.new(wait)
      end
      key = challenge_key(challenge)
      account_id = @redis.call.get(key).try(&.to_i64?) || raise ChallengeInvalid.new
      if @challenge_throttle.attempt(key) # five wrong codes: the challenge is burned, the password must be entered again
        @redis.call.del(key)
        raise ChallengeInvalid.new
      end

      verified = verify(account_id, code)
      raise ChallengeInvalid.new unless @redis.call.del(key) == 1

      @challenge_throttle.succeeded(key)
      {account_id, verified}
    end

    # The account a challenge was opened for, if it still stands; for the audit row of a failed second step.
    def account_of(challenge : String) : Int64?
      return unless challenge.bytesize <= 100

      @redis.call.get(challenge_key(challenge)).try(&.to_i64?)
    end

    # Secrets are sealed with `JOOBQUI_SECRETS_KEY`, and fall back to `SESSION_SECRET` only where that is a convenience (a
    # development machine). Rotating the session secret is routine, and it would make every enrolled secret unreadable, locking
    # the people who rely on it out; so in production a factor is not enrolled until a key of its own is set.
    def self.production_without_key?(env = ENV) : Bool
      env["CRYSTAL_ENV"]? == "production" && env["JOOBQUI_SECRETS_KEY"]?.try(&.strip.presence).nil?
    end

    def self.new_codes : Array(String)
      Array.new(CODES) do
        raw = Base32.encode(Random::Secure.random_bytes(10)) # 80 bits
        raw.scan(/.{4}/).map(&.[0]).join(SEPARATOR)
      end
    end

    # Recovery codes are kept as hashes, and 80 bits of randomness make a stolen hash worthless. The account is part of
    # the input, so equal codes of two accounts do not share a hash.
    def self.hash_code(account_id : Int64, code : String) : String
      Digest::SHA256.hexdigest("joobqui:mfa-recovery\0#{account_id}\0#{normalize(code)}")
    end

    def self.normalize(code : String) : String
      code.upcase.delete(" -")
    end

    private def recovery(account_id : Int64, given : String) : Verified?
      wanted = Service.hash_code(account_id, given)
      known = @store.recovery_hashes(account_id)
      match = nil.as(String?)
      known.each { |hash| match = hash if ::Crypto::Subtle.constant_time_compare(hash, wanted) } # all of them: no early exit
      match && @store.consume_recovery(account_id, match) ? Verified.new("recovery", known.size - 1) : nil
    end

    # Counts a try against the account and refuses once there have been too many.
    private def guard(account_id : Int64) : Nil
      if wait = @account_throttle.attempt(account_key(account_id))
        raise TooManyRequests.new(wait)
      end
    end

    private def account_key(account_id : Int64) : String
      "account:#{account_id}"
    end

    private def challenge_key(id : String) : String
      "#{PREFIX}#{Digest::SHA256.hexdigest(id)}"
    end

    private def seal(account_id : Int64, secret : String) : String
      @box.seal(secret, "mfa:#{account_id}")
    end

    private def open(account_id : Int64, sealed : String) : String
      @box.open(sealed, "mfa:#{account_id}")
    rescue Notifications::SecretBox::Unreadable
      # The key changed since enrolment: nothing can be proved with this secret. Say so without saying more.
      raise Unavailable.new("The second factor cannot be read; ask an admin to reset it.")
    end
  end
end
