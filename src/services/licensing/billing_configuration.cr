module JoobQUI::Licensing
  # Stripe billing settings of the control plane, read once at start. Every refusal is an `ArgumentError` naming
  # configuration keys only (never a value), so `serve` and `doctor` stop before anything is sold wrongly.
  struct BillingConfiguration
    KEYS = %w[JOOBQUI_STRIPE_SECRET_KEY JOOBQUI_STRIPE_SECRET_KEY_FILE JOOBQUI_STRIPE_WEBHOOK_SECRET JOOBQUI_STRIPE_WEBHOOK_SECRET_FILE JOOBQUI_STRIPE_SELF_HOSTED_PRICE JOOBQUI_STRIPE_PRO_PRICE JOOBQUI_STRIPE_PRO_ANNUAL_PRICE JOOBQUI_STRIPE_STARTER_PRICE JOOBQUI_STRIPE_TEAM_PRICE JOOBQUI_STRIPE_ENTERPRISE_PRICE JOOBQUI_STRIPE_ENTERPRISE_ANNUAL_PRICE]

    getter secret : String
    getter webhook_secret : String
    getter origin : String
    getter prices : Hash(String, String)
    # Further prices (price id => tier) that buy a plan Checkout also sells, such as the annual ones.
    getter also_prices : Hash(String, String)
    getter? live : Bool
    getter grace_days : Int32

    def self.configured?(env = ENV) : Bool
      # An empty value (a Render `sync: false` variable not filled in yet) does not count.
      KEYS.any? { |key| env[key]?.presence }
    end

    # `issuer` is the Authly issuer (`JOOBQUI_AUTH_ISSUER`), nil when identity is not configured.
    def self.from_env(env, issuer : String?) : self
      # Without Authly, licence keys are signed with a key generated at each start (Identity::Settings.default):
      # every key sold would stop verifying at the next deploy.
      raise ArgumentError.new("Stripe billing requires Authly identity: set JOOBQUI_AUTH_MODE=authly, JOOBQUI_AUTH_ISSUER and the signing keys") unless issuer
      secret = JoobQUI::ControlPlane::Configuration.secret(env, "JOOBQUI_STRIPE_SECRET_KEY")
      webhook = JoobQUI::ControlPlane::Configuration.secret(env, "JOOBQUI_STRIPE_WEBHOOK_SECRET")
      flag = env["JOOBQUI_STRIPE_LIVE_MODE"]? || "true"
      raise ArgumentError.new("JOOBQUI_STRIPE_LIVE_MODE must be true or false") unless %w[true false].includes?(flag)
      live = flag == "true"
      key_live = if secret.starts_with?("sk_live_") || secret.starts_with?("rk_live_")
                   true
                 elsif secret.starts_with?("sk_test_") || secret.starts_with?("rk_test_")
                   false
                 else
                   raise ArgumentError.new("JOOBQUI_STRIPE_SECRET_KEY must be a Stripe secret (sk_) or restricted (rk_) key")
                 end
      raise ArgumentError.new("JOOBQUI_STRIPE_SECRET_KEY is a #{key_live ? "live" : "test"}-mode key but JOOBQUI_STRIPE_LIVE_MODE=#{flag}") unless key_live == live
      raw_origin = env["JOOBQUI_PUBLIC_ORIGIN"]? || raise ArgumentError.new("Missing JOOBQUI_PUBLIC_ORIGIN")
      origin = begin
        Licensing.origin(raw_origin)
      rescue Failure
        raise ArgumentError.new("JOOBQUI_PUBLIC_ORIGIN must be an HTTPS origin")
      end
      normalized_issuer = begin
        Licensing.origin(issuer)
      rescue Failure
        raise ArgumentError.new("JOOBQUI_AUTH_ISSUER must be an HTTPS origin")
      end
      # The issuer is baked into every licence key; the portal's links and Stripe's return URLs use the origin.
      raise ArgumentError.new("JOOBQUI_AUTH_ISSUER must equal JOOBQUI_PUBLIC_ORIGIN") unless normalized_issuer == origin
      # The prices Checkout sells: Pro, and Enterprise when it has one. Starter and Team are retired: their prices stay
      # known so a subscriber keeps the plan, and nothing new is sold with them. One of Pro or Starter is required.
      prices = {} of String => String
      pro = env["JOOBQUI_STRIPE_PRO_PRICE"]?.presence
      starter = env["JOOBQUI_STRIPE_STARTER_PRICE"]?.presence || env["JOOBQUI_STRIPE_SELF_HOSTED_PRICE"]?.presence
      raise ArgumentError.new("Missing JOOBQUI_STRIPE_PRO_PRICE (or the older JOOBQUI_STRIPE_STARTER_PRICE / JOOBQUI_STRIPE_SELF_HOSTED_PRICE)") unless pro || starter
      pro.try { |price| prices["pro"] = price }
      starter.try { |price| prices["starter"] = price }
      env["JOOBQUI_STRIPE_TEAM_PRICE"]?.presence.try { |price| prices["team"] = price }
      env["JOOBQUI_STRIPE_ENTERPRISE_PRICE"]?.presence.try { |price| prices["enterprise"] = price }
      # Further prices of a plan (an annual one, one sales created): they buy the same tier.
      also = {} of String => String
      env["JOOBQUI_STRIPE_PRO_ANNUAL_PRICE"]?.presence.try { |price| also[price] = "pro" }
      env["JOOBQUI_STRIPE_ENTERPRISE_ANNUAL_PRICE"]?.presence.try { |price| also[price] = "enterprise" }
      prices.each do |tier, price|
        raise ArgumentError.new("JOOBQUI_STRIPE_#{tier.upcase}_PRICE must be a Stripe price id (price_...)") unless /\Aprice_[A-Za-z0-9]{1,200}\z/.matches?(price)
      end
      also.each_key do |price|
        raise ArgumentError.new("JOOBQUI_STRIPE_*_ANNUAL_PRICE must be a Stripe price id (price_...)") unless /\Aprice_[A-Za-z0-9]{1,200}\z/.matches?(price)
      end
      raise ArgumentError.new("JOOBQUI_STRIPE_TEAM_PRICE must differ from the Starter price") if starter && prices["team"]? == starter
      raise ArgumentError.new("JOOBQUI_STRIPE_ENTERPRISE_PRICE must differ from the Starter and Team prices") if starter && (e = prices["enterprise"]?) && (e == starter || e == prices["team"]?)
      every = prices.values + also.keys
      raise ArgumentError.new("The JOOBQUI_STRIPE_*_PRICE values must all be different Stripe prices") unless every.uniq.size == every.size
      grace = (env["JOOBQUI_BILLING_GRACE_DAYS"]? || "7").to_i? || raise ArgumentError.new("JOOBQUI_BILLING_GRACE_DAYS must be 0 to 30")
      raise ArgumentError.new("JOOBQUI_BILLING_GRACE_DAYS must be 0 to 30") unless (0..30).includes?(grace)
      new(secret, webhook, origin, prices, live, grace, also)
    end

    def initialize(@secret, @webhook_secret, @origin, @prices, @live, @grace_days, @also_prices = {} of String => String)
    end

    def inspect(io : IO) : Nil
      io << "Licensing::BillingConfiguration(" << (@live ? "live" : "test") << ", tiers: " << @prices.keys.join(',') << ")"
    end

    def to_s(io : IO) : Nil
      inspect(io)
    end
  end
end
