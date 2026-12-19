require "./pro_token"

module JoobQUI::Licensing
  # The policy that decides a Pro token's shape. Pure given a signing key: the ledger supplies org state, this
  # computes claims and mints. `nil` when the portal has no signing key (then no Pro token is distributed: a
  # deployment built before 0.9.0 runs Core only; later builds need no token).
  class ProIssuer
    # The licence's offline grace (7 days) plus one: a copy that ignores refusals keeps Pro only that long.
    DEFAULT_TTL_DAYS =    8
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

    # A paid token, bound to the deployment whose check-in asked for it (`dep`). `exp` = `now + ttl_days`, never later than `paid_until + grace_days` (so shortening the TTL
    # makes a cancellation take effect sooner, and a long TTL can never outlive the paid period plus grace).
    # Returns nil when the cap has already passed (no usable paid token).
    def mint_paid(
      subject : String,
      deployment : String,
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
        deployment: deployment,
      )
    end

    # A trial token, bound to one server of the trial (`deployment`) and ending at `expires_at`: the portal renews it
    # at each check-in, a day at a time, until the trial ends. No grace follows it. Without `deployment` and
    # `expires_at` it is the key issued before trials were connected (14 days, any server): the portal no longer
    # issues one, and specs use it for servers that still hold such a key.
    def mint_trial(subject : String, tier : String = "trial", servers : Int32 = 1, now : Time = Time.utc, deployment : String? = nil, expires_at : Time? = nil) : String
      ProToken.mint(
        subject: subject,
        type: ProToken::Type::Trial,
        tier: tier,
        servers: servers,
        issued_at: now,
        expires_at: expires_at || now + ProToken::TRIAL_LIFETIME,
        signing_key: @key.seed,
        kid: @key.kid,
        deployment: deployment,
      )
    end
  end
end
