require "./pro_token"

module JoobQUI::Licensing
  # The policy that decides a Pro token's shape. Pure given a signing key: the ledger supplies org state, this
  # computes claims and mints. `nil` when the portal has no signing key (then no Pro token is distributed and the
  # deployment runs Core only, exactly as an unlicensed one).
  class ProIssuer
    DEFAULT_TTL_DAYS =   30
    MIN_TTL_DAYS     =    1
    MAX_TTL_DAYS     = 3650

    getter key : ProSigningKey::Key

    def initialize(@key : ProSigningKey::Key)
    end

    # Built from the environment; nil when no signing key is configured (fails closed in production via
    # `ProSigningKey.require!`).
    def self.from_env(env = ENV) : ProIssuer?
      key = ProSigningKey.require!(env)
      key ? new(key) : nil
    end

    # The platform-wide default key lifetime (`JOOBQUI_PRO_KEY_TTL_DAYS`), bounded; an organisation overrides it
    # with its own `pro_key_ttl_days`.
    def self.default_ttl_days(env = ENV) : Int32
      raw = env["JOOBQUI_PRO_KEY_TTL_DAYS"]?.try(&.strip.presence).try(&.to_i?) || DEFAULT_TTL_DAYS
      raw.clamp(MIN_TTL_DAYS, MAX_TTL_DAYS)
    end

    # A paid token. `exp` = `now + ttl_days`, never later than `paid_until + grace_days` (so shortening the TTL
    # makes a cancellation take effect sooner, and a long TTL can never outlive the paid period plus grace).
    # Returns nil when the cap has already passed (no usable paid token).
    def mint_paid(
      subject : String,
      tier : String,
      servers : Int32,
      paid_until : Time,
      ttl_days : Int32,
      grace_days : Int32,
      now : Time = Time.utc,
    ) : String?
      ttl = ttl_days.clamp(MIN_TTL_DAYS, MAX_TTL_DAYS)
      cap = paid_until + grace_days.days
      exp = {now + ttl.days, cap}.min
      return nil unless exp > now
      ProToken.mint(
        subject: subject,
        type: ProToken::Type::Paid,
        tier: tier,
        servers: servers < 1 ? 1 : servers,
        issued_at: now,
        expires_at: exp,
        signing_key: @key.seed,
        kid: @key.kid,
      )
    end

    # A trial token: fixed 14-day lifetime, anywhere. Issued at most once per organisation (the caller enforces
    # the once-only guard).
    def mint_trial(subject : String, tier : String = "trial", servers : Int32 = 1, now : Time = Time.utc) : String
      ProToken.mint(
        subject: subject,
        type: ProToken::Type::Trial,
        tier: tier,
        servers: servers,
        issued_at: now,
        expires_at: now + ProToken::TRIAL_LIFETIME,
        signing_key: @key.seed,
        kid: @key.kid,
      )
    end

    # A developer token: free, refused in production by the verifier. Fixed lifetime (the platform default TTL).
    def mint_developer(subject : String, ttl_days : Int32, servers : Int32 = 1, now : Time = Time.utc) : String
      ttl = ttl_days.clamp(MIN_TTL_DAYS, MAX_TTL_DAYS)
      ProToken.mint(
        subject: subject,
        type: ProToken::Type::Developer,
        tier: "developer",
        servers: servers,
        issued_at: now,
        expires_at: now + ttl.days,
        signing_key: @key.seed,
        kid: @key.kid,
      )
    end
  end
end
