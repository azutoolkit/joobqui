module JoobQUI::Licensing
  # Stripe billing settings of the control plane, read once at start. Every refusal is an `ArgumentError` naming
  # configuration keys only (never a value), so `serve` and `doctor` stop before anything is sold wrongly.
  struct BillingConfiguration
    SECRET_KEYS = %w[JOOBQUI_STRIPE_SECRET_KEY JOOBQUI_STRIPE_SECRET_KEY_FILE JOOBQUI_STRIPE_WEBHOOK_SECRET JOOBQUI_STRIPE_WEBHOOK_SECRET_FILE]
    PRICE_KEYS  = Plan::KEYS.map { |key| "JOOBQUI_STRIPE_#{key.upcase}_PRICE" }
    # Names this version no longer reads (Starter and Team are retired); an environment still setting only them is told.
    RETIRED = %w[JOOBQUI_STRIPE_SELF_HOSTED_PRICE JOOBQUI_STRIPE_STARTER_PRICE JOOBQUI_STRIPE_TEAM_PRICE JOOBQUI_STRIPE_ENTERPRISE_PRICE]

    getter secret : String
    getter webhook_secret : String
    getter origin : String
    getter prices : Hash(String, String)
    getter? live : Bool
    getter grace_days : Int32
    getter hosted_domain : String?
    getter? terms_consent : Bool

    def self.configured?(env = ENV) : Bool
      # An empty value (a Render `sync: false` variable not filled in yet) does not count.
      (SECRET_KEYS + PRICE_KEYS).any? { |key| env[key]?.presence }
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
      prices = {} of String => String
      Plan::KEYS.each { |key| env[price_variable(key)]?.presence.try { |price| prices[key] = price } }
      if Plan::BASE.keys.none? { |key| prices.has_key?(key) }
        retired = RETIRED.any? { |name| env[name]?.presence } ? " (the Starter, Team, Enterprise and self-hosted price variables are no longer read)" : ""
        raise ArgumentError.new("Set at least one of #{Plan::BASE.keys.map { |key| price_variable(key) }.join(", ")}#{retired}")
      end
      prices.each do |key, price|
        raise ArgumentError.new("#{price_variable(key)} must be a Stripe price id (price_...)") unless /\Aprice_[A-Za-z0-9]{1,200}\z/.matches?(price)
      end
      seen = {} of String => String
      prices.each do |key, price|
        if other = seen[price]?
          raise ArgumentError.new("#{price_variable(key)} must differ from #{price_variable(other)}")
        end
        seen[price] = key
      end
      prices.each_key do |key|
        plan = Plan.parse(key)
        next unless plan.add_on?
        base = Plan::BASE.values.find { |candidate| candidate.tier == plan.tier && candidate.interval == plan.interval }
        raise ArgumentError.new("#{price_variable(key)} needs #{price_variable(base.not_nil!.key)}: Stripe bills every item of a subscription on one interval") unless base && prices.has_key?(base.key)
      end
      grace = (env["JOOBQUI_BILLING_GRACE_DAYS"]? || "7").to_i? || raise ArgumentError.new("JOOBQUI_BILLING_GRACE_DAYS must be 0 to 30")
      raise ArgumentError.new("JOOBQUI_BILLING_GRACE_DAYS must be 0 to 30") unless (0..30).includes?(grace)
      new(secret, webhook, origin, prices, live, grace, hosted_domain(env), terms_consent(env))
    end

    # `JOOBQUI_STRIPE_TERMS_CONSENT=true` makes Checkout ask for the Terms checkbox. Turn it on only once the Terms and Privacy
    # URLs are set in the Stripe Dashboard (Settings > Public details): Stripe refuses to create a session without them.
    def self.terms_consent(env) : Bool
      value = env["JOOBQUI_STRIPE_TERMS_CONSENT"]?.try(&.strip).presence || "false"
      raise ArgumentError.new("JOOBQUI_STRIPE_TERMS_CONSENT must be true or false") unless %w[true false].includes?(value)
      value == "true"
    end

    # The Stripe custom domain (`JOOBQUI_STRIPE_HOSTED_DOMAIN`, a bare host name), or nil when Stripe's own are used.
    def self.hosted_domain(env) : String?
      value = env["JOOBQUI_STRIPE_HOSTED_DOMAIN"]?.try(&.strip.downcase).presence
      return nil unless value
      raise ArgumentError.new("JOOBQUI_STRIPE_HOSTED_DOMAIN must be a host name such as pay.example.com") unless /\A(?=.{1,253}\z)([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}\z/.matches?(value)
      value
    end

    def self.price_variable(key : String) : String
      "JOOBQUI_STRIPE_#{key.upcase}_PRICE"
    end

    def initialize(@secret, @webhook_secret, @origin, @prices, @live, @grace_days, @hosted_domain = nil, @terms_consent = false)
    end

    def inspect(io : IO) : Nil
      io << "Licensing::BillingConfiguration(" << (@live ? "live" : "test") << ", tiers: " << @prices.keys.join(',') << ")"
    end

    def to_s(io : IO) : Nil
      inspect(io)
    end
  end
end
