require "spec"
require "../../src/cli/control_plane_cli"
require "azu/testing"

module PaidLicenseSpec
  alias L = JoobQUI::Licensing
  alias CP = JoobQUI::ControlPlane
  alias T = JoobQPro::Tenancy

  class LostAuditLedger < L::Ledger
    def record_billing(actor : L::Actor, action : String, detail : String) : Nil
      raise DB::Error.new("audit table gone")
    end
  end

  class FakeLimiter < CP::RateLimiter
    property enabled = true

    def allow?(bucket : String, limit : Int32, seconds : Int32 = 60) : Bool
      enabled
    end
  end

  class HTTP < L::BillingHTTP
    property value : JSON::Any
    getter calls = [] of {String, String, String?}

    def initialize(@value); end

    def call(method : String, path : String, params : URI::Params, key : String? = nil) : JSON::Any
      calls << {method, path, key}
      value
    end
  end

  class RecordingHTTP < L::BillingHTTP
    getter params = [] of URI::Params
    getter keys = [] of String?

    def initialize(@value : JSON::Any); end

    def call(method : String, path : String, params : URI::Params, key : String? = nil) : JSON::Any
      @params << params
      @keys << key
      @value
    end
  end

  class Gateway < L::BillingGateway
    property eligible = true
    property arrears_since : Time? = nil
    property sold = [PL::L::Plan.parse("pro_monthly"), PL::L::Plan.parse("pro_yearly")]
    getter last_plan : PL::L::Plan? = nil

    def plans : Array(PL::L::Plan)
      sold
    end

    property customer_id = "cus_license_test"
    property subscription_id = "sub_license_test"
    getter reads = 0

    def customer(organization_id : UUID) : String
      customer_id
    end

    property open_subscription = false
    property open = [] of PL::L::OpenCheckout
    getter expired = [] of String
    getter created = [] of String

    def open_subscription?(customer_id : String) : Bool
      open_subscription
    end

    def open_checkouts(customer_id : String) : Array(PL::L::OpenCheckout)
      open
    end

    def expire_checkout(id : String) : Nil
      @expired << id
    end

    def checkout(customer_id : String, organization_id : UUID, key : String, plan : PL::L::Plan) : String
      @last_plan = plan
      @created << key
      "https://checkout.stripe.com/c/pay/test"
    end

    def portal(customer_id : String) : String
      "https://billing.stripe.com/p/session/test"
    end

    def subscription(id : String) : L::Subscription
      @reads += 1
      L::Subscription.new(customer_id, id, eligible ? "active" : "past_due", Time.utc + 30.days, eligible, "pro", eligible ? nil : arrears_since)
    end

    def customer_for_charge(id : String) : String
      customer_id
    end
  end

  class CapturingMailer < JoobQUI::SmtpClient
    getter sent = [] of {String, String, String}
    getter texts = [] of String?

    def initialize
      super("localhost", 25, "", "", "noreply@example.test", "Test")
    end

    def deliver(to : String, subject : String, html_body : String, text_body : String? = nil) : Nil
      sent << {to, subject, html_body}
      texts << text_body
    end
  end

  # A mailer that takes `delay` to deliver, to see whether a caller waits for it.
  class SlowMailer < CapturingMailer
    property delay : Time::Span = 3.seconds

    def deliver(to : String, subject : String, html_body : String, text_body : String? = nil) : Nil
      sleep delay
      super
    end
  end

  def self.token_in(html : String) : String
    html.match(/#token=([0-9a-f]{64})/).not_nil![1]
  end

  def self.past_due_subscription
    value = subscription
    value.as_h["status"] = JSON::Any.new("past_due")
    value.as_h["current_period_start"] = JSON::Any.new((Time.utc - 2.days).to_unix)
    value["latest_invoice"].as_h["paid"] = JSON::Any.new(false)
    value["latest_invoice"].as_h["status"] = JSON::Any.new("open")
    value["latest_invoice"].as_h["amount_paid"] = JSON::Any.new(0_i64)
    value["latest_invoice"]["charge"].as_h["paid"] = JSON::Any.new(false)
    value
  end

  def self.subscription
    JSON.parse({id: "sub_paid", customer: "cus_paid", status: "active", livemode: false, current_period_end: (Time.utc + 30.days).to_unix, items: {data: [{price: {id: "price_selfhost"}, quantity: 1}]}, latest_invoice: {paid: true, status: "paid", amount_paid: 2000, charge: {paid: true, refunded: false, disputed: false}, lines: {data: [{price: {id: "price_selfhost"}, period: {end: (Time.utc + 30.days).to_unix}}]}}}.to_json)
  end
end

alias PL = PaidLicenseSpec

describe "Smart Token specification and offline verification" do
  it "mints and parses a valid smart token with RS256 claims and secret" do
    rsa = OpenSSL::PKey::RSA.new(2048)
    key_pem = rsa.to_pem
    public_pem = rsa.public_key.to_pem

    deployment_id = UUID.random
    secret = Random::Secure.hex(32)
    claims = JoobQUI::Licensing::EntitlementClaims.new(
      iss: "https://control.example.com",
      org: UUID.random.to_s,
      cid: deployment_id.to_s,
      origin: "https://queues.example",
      tier: "enterprise",
      max_users: 0,
      max_deployments: 10,
      sso_allowed: true,
      iat: Time.utc.to_unix,
      exp: (Time.utc + 30.days).to_unix
    )

    smart_token = JoobQUI::Licensing::SmartToken.mint(claims, secret, key_pem)
    smart_token.should start_with("jq_lic_")
    smart_token.should contain(".")

    # Offline verification with public key
    token = JoobQUI::Licensing::SmartToken.parse(smart_token, public_pem)
    token.expired?.should be_false
    token.claims.deployment_id.should eq(deployment_id)
    token.claims.tier_enum.should eq(JoobQUI::Licensing::Tier::Enterprise)
    token.claims.max_users.should eq(0)
    token.claims.max_deployments.should eq(10)
    token.claims.sso_allowed.should be_true

    # Secret verification check
    token.secret.should eq(secret)
    Crypto::Subtle.constant_time_compare(token.secret, secret).should be_true
    Crypto::Subtle.constant_time_compare(token.secret, "0" * 64).should be_false
  end

  it "verifies decoupled expiry check for expired tokens" do
    rsa = OpenSSL::PKey::RSA.new(2048)
    key_pem = rsa.to_pem
    public_pem = rsa.public_key.to_pem

    deployment_id = UUID.random
    secret = Random::Secure.hex(32)
    claims = JoobQUI::Licensing::EntitlementClaims.new(
      iss: "https://control.example.com",
      org: UUID.random.to_s,
      cid: deployment_id.to_s,
      origin: "https://queues.example",
      tier: "enterprise",
      max_users: 0,
      max_deployments: 100,
      sso_allowed: true,
      iat: (Time.utc - 30.days).to_unix,
      exp: (Time.utc - 1.day).to_unix
    )

    smart_token = JoobQUI::Licensing::SmartToken.mint(claims, secret, key_pem)
    token = JoobQUI::Licensing::SmartToken.parse(smart_token, public_pem)
    token.expired?.should be_true
  end

  it "rejects tampered tokens" do
    rsa = OpenSSL::PKey::RSA.new(2048)
    key_pem = rsa.to_pem
    public_pem = rsa.public_key.to_pem

    deployment_id = UUID.random
    secret = Random::Secure.hex(32)
    claims = JoobQUI::Licensing::EntitlementClaims.new(
      iss: "https://control.example.com",
      org: UUID.random.to_s,
      cid: deployment_id.to_s,
      origin: "https://queues.example",
      tier: "pro",
      max_users: 5,
      max_deployments: 1,
      sso_allowed: false,
      iat: Time.utc.to_unix,
      exp: (Time.utc + 30.days).to_unix
    )

    smart_token = JoobQUI::Licensing::SmartToken.mint(claims, secret, key_pem)
    tampered = smart_token + "tamper"
    expect_raises(JoobQUI::Licensing::Failure, "invalid_license_token") do
      JoobQUI::Licensing::SmartToken.parse(tampered, public_pem)
    end
  end
end

describe "Licence verification keys" do
  it "refuses a licence whose key id is not in the ring, but still reads one with no key id" do
    rsa = OpenSSL::PKey::RSA.new(2048)
    claims = JoobQUI::Licensing::EntitlementClaims.new(
      iss: "https://control.example.com", org: UUID.random.to_s, cid: UUID.random.to_s, origin: "https://queues.example",
      tier: "enterprise", max_users: 0, max_deployments: 10, sso_allowed: true,
      iat: Time.utc.to_unix, exp: (Time.utc + 30.days).to_unix
    )
    secret = Random::Secure.hex(32)
    ring = {"current" => rsa.public_key.to_pem}

    JoobQUI::Licensing::SmartToken.parse(JoobQUI::Licensing::SmartToken.mint(claims, secret, rsa.to_pem, "current"), ring).secret.should eq(secret)
    JoobQUI::Licensing::SmartToken.parse(JoobQUI::Licensing::SmartToken.mint(claims, secret, rsa.to_pem), ring).secret.should eq(secret)
    expect_raises(JoobQUI::Licensing::Failure, "invalid_license_token") do
      JoobQUI::Licensing::SmartToken.parse(JoobQUI::Licensing::SmartToken.mint(claims, secret, rsa.to_pem, "retired"), ring)
    end
  end
end

describe "Multi-tier Stripe pricing and checkout" do
  it "accepts the console's checkout body (the chosen tier) instead of refusing it as an unknown field" do
    # The console posts {"tier": "..."}; a field-less strict contract made Azu answer 422 bad_request.
    PL::CP::LicensingCheckoutRequest.from_json(%({"tier":"pro"})).tier.should eq("pro")
    PL::CP::LicensingCheckoutRequest.from_json("{}").tier.should be_nil
    PL::CP::LicensingCheckoutRequest.from_json(%({"tier":"pro","billing":"yearly"})).billing.should eq("yearly")
    PL::CP::LicensingCheckoutRequest.from_json("{}").billing.should be_nil
    expect_raises(JSON::SerializableError) { PL::CP::LicensingCheckoutRequest.from_json(%({"billing":5})) }
    expect_raises(JSON::SerializableError) { PL::CP::LicensingCheckoutRequest.from_json(%({"billing":["yearly"]})) }
    expect_raises(JSON::SerializableError) { PL::CP::LicensingCheckoutRequest.from_json(%({"tier":"pro","extra":1})) }
    expect_raises(JSON::SerializableError) { PL::CP::LicensingRequest.from_json(%({"tier":"pro"})) }
  end

  it "maps each plan to its own price and sells only the base plans that have one" do
    http = PL::HTTP.new(PL.subscription)
    gateway = PL::L::StripeGateway.new(http, {"pro_monthly" => "price_promonthly1", "pro_yearly" => "price_proyearly1", "pro_extra_deployment_monthly" => "price_extramonthly1"}, "https://console.example", false)
    gateway.price_for(PL::L::Plan.parse("pro_yearly")).should eq("price_proyearly1")
    gateway.plans.map(&.key).should eq(%w[pro_monthly pro_yearly])
    gateway.tiers.should eq(%w[pro])
    expect_raises(PL::L::Failure, "tier_not_self_serve") { gateway.price_for(PL::L::Plan.parse("enterprise_yearly")) }
    gateway.tier_for_price("price_proyearly1").should eq("pro")
    gateway.plan_for_price("price_extramonthly1").try(&.key).should eq("pro_extra_deployment_monthly")
    gateway.valid_price?("price_promonthly1").should be_true
    gateway.valid_price?("price_extramonthly1").should be_false # an add-on never licenses a subscription by itself
    gateway.valid_price?("price_invalid").should be_false
    expect_raises(PL::L::Failure, "stripe_prices_not_distinct") do
      PL::L::StripeGateway.new(http, {"pro_monthly" => "price_same", "pro_yearly" => "price_same"}, "https://console.example", false)
    end
    expect_raises(PL::L::Failure, "stripe_price_required") do
      PL::L::StripeGateway.new(http, {"pro_extra_deployment_monthly" => "price_extramonthly1"}, "https://console.example", false)
    end
    expect_raises(PL::L::Failure, "invalid_license_plan") { PL::L::StripeGateway.new(http, {"team" => "price_team1"}, "https://console.example", false) }
  end

  it "does not sell Enterprise through Checkout even with its price configured, and still licenses a subscription on it" do
    prices = {"pro_monthly" => "price_promonthly1", "enterprise_yearly" => "price_entyearly1"}
    gateway = PL::L::StripeGateway.new(PL::HTTP.new(PL.subscription), prices, "https://console.example", false)
    gateway.plans.map(&.key).should eq(%w[pro_monthly]) # the catalog's "self_serve": false
    gateway.tiers.should eq(%w[pro])
    gateway.valid_price?("price_entyearly1").should be_true # a subscription made for the customer on an order form
    PL::L::Tier::Enterprise.self_serve?.should be_false
    PL::L::Tier::Pro.self_serve?.should be_true
  end

  it "reads a customer's open subscriptions and open Checkout sessions from Stripe, and expires a session" do
    subs = ->(statuses : Array(String), more : Bool) { JSON.parse({has_more: more, data: statuses.map { |status| {status: status} }}.to_json) }
    prices = {"pro_monthly" => "price_promonthly1"}
    open = ->(value : JSON::Any) { PL::L::StripeGateway.new(PL::HTTP.new(value), prices, "https://app.joobq.io", false).open_subscription?("cus_test123") }
    open.call(subs.call(%w[canceled incomplete incomplete_expired], false)).should be_false
    %w[active past_due unpaid trialing paused].each { |status| open.call(subs.call(["canceled", status], false)).should be_true }
    open.call(subs.call([] of String, true)).should be_true

    sessions = JSON.parse({data: [
      {id: "cs_test_a1", url: "https://checkout.stripe.com/c/pay/a", metadata: {joobqui_plan: "pro_monthly"}},
      {id: "cs_test_b1", url: "https://evil.example/pay", metadata: {} of String => String},
    ]}.to_json)
    http = PL::HTTP.new(sessions)
    gateway = PL::L::StripeGateway.new(http, prices, "https://app.joobq.io", false)
    gateway.open_checkouts("cus_test123").should eq([
      PL::L::OpenCheckout.new("cs_test_a1", "pro_monthly", "https://checkout.stripe.com/c/pay/a"),
      PL::L::OpenCheckout.new("cs_test_b1", nil, nil), # an address that is not Stripe's is never handed back
    ])
    gateway.expire_checkout("cs_test_a1")
    http.calls.last.should eq({"POST", "/v1/checkout/sessions/cs_test_a1/expire", nil})
    expect_raises(PL::L::Failure, "invalid_billing_reference") { gateway.expire_checkout("../customers/cus_1") }
  end

  it "accepts a checkout or portal address on the Stripe custom domain only when it is configured" do
    prices = {"pro_monthly" => "price_promonthly1"}
    custom = JSON.parse({url: "https://pay.joobq.io/c/pay/cs_live_abc"}.to_json)
    plan = PL::L::Plan.parse("pro_monthly")
    with_domain = PL::L::StripeGateway.new(PL::RecordingHTTP.new(custom), prices, "https://app.joobq.io", true, "pay.joobq.io")
    with_domain.checkout("cus_test123", UUID.random, "key-1", plan).should eq("https://pay.joobq.io/c/pay/cs_live_abc")
    with_domain.portal("cus_test123").should eq("https://pay.joobq.io/c/pay/cs_live_abc")
    expect_raises(PL::L::Failure, "billing_redirect_invalid") { PL::L::StripeGateway.new(PL::RecordingHTTP.new(custom), prices, "https://app.joobq.io", true).checkout("cus_test123", UUID.random, "key-1", plan) }
    stripe_host = PL::L::StripeGateway.new(PL::RecordingHTTP.new(JSON.parse({url: "https://checkout.stripe.com/c/pay/cs_test"}.to_json)), prices, "https://app.joobq.io", true, "pay.joobq.io")
    stripe_host.checkout("cus_test123", UUID.random, "key-1", plan).should eq("https://checkout.stripe.com/c/pay/cs_test")
    ["https://evil.example/c/pay/x", "http://pay.joobq.io/c/pay/x", "https://pay.joobq.io.evil.example/x", "https://u:p@pay.joobq.io/x", "https://pay.joobq.io:8443/c/pay/x"].each do |url|
      forged = PL::RecordingHTTP.new(JSON.parse({url: url}.to_json))
      expect_raises(PL::L::Failure, "billing_redirect_invalid") { PL::L::StripeGateway.new(forged, prices, "https://app.joobq.io", true, "pay.joobq.io").checkout("cus_test123", UUID.random, "key-1", plan) }
    end
  end

  it "asks Checkout for tax, a billing address and tax ids, no promotion codes, and returns the session id" do
    recorder = PL::RecordingHTTP.new(JSON.parse({url: "https://checkout.stripe.com/c/pay/cs_test"}.to_json))
    gateway = PL::L::StripeGateway.new(recorder, {"pro_monthly" => "price_promonthly1", "pro_yearly" => "price_proyearly1"}, "https://app.joobq.io", false)
    gateway.checkout("cus_test123", UUID.random, "key-1", PL::L::Plan.parse("pro_yearly")).should eq("https://checkout.stripe.com/c/pay/cs_test")
    sent = recorder.params.last
    sent["line_items[0][price]"].should eq("price_proyearly1")
    sent["subscription_data[metadata][joobqui_tier]"].should eq("pro")
    sent["subscription_data[metadata][joobqui_plan]"].should eq("pro_yearly")
    sent["metadata[joobqui_plan]"].should eq("pro_yearly") # how an open session is matched to the plan asked for
    sent["automatic_tax[enabled]"].should eq("true")
    sent["billing_address_collection"].should eq("required")
    sent["customer_update[address]"].should eq("auto")
    sent["tax_id_collection[enabled]"].should eq("true")
    sent["allow_promotion_codes"].should eq("false")
    sent["success_url"].should eq("https://app.joobq.io/ui/licensing?checkout=complete&session_id={CHECKOUT_SESSION_ID}")
  end

  describe "the Terms at Checkout (#124)" do
    session = JSON.parse({url: "https://checkout.stripe.com/c/pay/cs_test"}.to_json)
    prices = {"pro_monthly" => "price_promonthly1"}
    plan = PL::L::Plan.parse("pro_monthly")

    it "records the Terms version on the session and the subscription, and asks for no consent by default" do
      recorder = PL::RecordingHTTP.new(session)
      PL::L::StripeGateway.new(recorder, prices, "https://app.joobq.io", false).checkout("cus_test123", UUID.random, "key-1", plan)
      sent = recorder.params.last
      sent["metadata[joobqui_terms_version]"].should eq(PL::CP::TERMS_VERSION)
      sent["subscription_data[metadata][joobqui_terms_version]"].should eq(PL::CP::TERMS_VERSION)
      sent.has_key?("consent_collection[terms_of_service]").should be_false
    end

    it "requires the Terms checkbox on the session when the consent is turned on" do
      recorder = PL::RecordingHTTP.new(session)
      PL::L::StripeGateway.new(recorder, prices, "https://app.joobq.io", false, nil, true).checkout("cus_test123", UUID.random, "key-1", plan)
      recorder.params.last["consent_collection[terms_of_service]"].should eq("required")
    end

    it "asks Stripe for a new session when the Terms version or the consent changes, not for the same one with other parameters" do
      organization = UUID.random
      recorder = PL::RecordingHTTP.new(session)
      PL::L::StripeGateway.new(recorder, prices, "https://app.joobq.io", false).checkout("cus_test123", organization, "key-1", plan)
      PL::L::StripeGateway.new(recorder, prices, "https://app.joobq.io", false).checkout("cus_test123", organization, "key-1", plan)
      PL::L::StripeGateway.new(recorder, prices, "https://app.joobq.io", false, nil, true).checkout("cus_test123", organization, "key-1", plan)
      recorder.keys[0].should eq(recorder.keys[1])
      recorder.keys[0].should_not eq(recorder.keys[2])
      recorder.keys[0].not_nil!.should contain(PL::CP::TERMS_VERSION)
    end
  end
end

describe "Control-plane billing configuration" do
  issuer = "https://app.joobq.io"
  base = {
    "JOOBQUI_STRIPE_SECRET_KEY"        => "rk_test_" + "a" * 24,
    "JOOBQUI_STRIPE_WEBHOOK_SECRET"    => "whsec_" + "b" * 32,
    "JOOBQUI_STRIPE_PRO_MONTHLY_PRICE" => "price_promonthly1",
    "JOOBQUI_STRIPE_PRO_YEARLY_PRICE"  => "price_proyearly1",
    "JOOBQUI_STRIPE_LIVE_MODE"         => "false",
    "JOOBQUI_PUBLIC_ORIGIN"            => "https://app.joobq.io",
  }

  it "reads the Terms consent switch: off by default, true or false, nothing else" do
    PL::L::BillingConfiguration.from_env(base, issuer).terms_consent?.should be_false
    PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_STRIPE_TERMS_CONSENT" => "false"}), issuer).terms_consent?.should be_false
    PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_STRIPE_TERMS_CONSENT" => "true"}), issuer).terms_consent?.should be_true
    expect_raises(ArgumentError, /JOOBQUI_STRIPE_TERMS_CONSENT must be true or false/) { PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_STRIPE_TERMS_CONSENT" => "yes"}), issuer) }
  end

  it "accepts a consistent test-mode configuration" do
    config = PL::L::BillingConfiguration.from_env(base, issuer)
    config.live?.should be_false
    config.prices.should eq({"pro_monthly" => "price_promonthly1", "pro_yearly" => "price_proyearly1"})
    config.grace_days.should eq(7)
    config.inspect.should_not contain("rk_test_")
  end

  it "reads the Stripe custom domain, refuses what is not a bare host name" do
    PL::L::BillingConfiguration.from_env(base, issuer).hosted_domain.should be_nil
    PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_STRIPE_HOSTED_DOMAIN" => "  Pay.Joobq.io "}), issuer).hosted_domain.should eq("pay.joobq.io")
    PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_STRIPE_HOSTED_DOMAIN" => ""}), issuer).hosted_domain.should be_nil
    ["https://pay.joobq.io", "pay.joobq.io/c", "pay joobq.io", "localhost", "pay.joobq.io:443"].each do |bad|
      expect_raises(ArgumentError, /JOOBQUI_STRIPE_HOSTED_DOMAIN must be a host name/) { PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_STRIPE_HOSTED_DOMAIN" => bad}), issuer) }
    end
  end

  it "refuses Stripe without Authly identity" do
    expect_raises(ArgumentError, /requires Authly/) { PL::L::BillingConfiguration.from_env(base, nil) }
  end

  it "refuses a key whose mode disagrees with JOOBQUI_STRIPE_LIVE_MODE" do
    expect_raises(ArgumentError, /test-mode key but JOOBQUI_STRIPE_LIVE_MODE=true/) { PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_STRIPE_LIVE_MODE" => "true"}), issuer) }
    expect_raises(ArgumentError, /live-mode key but JOOBQUI_STRIPE_LIVE_MODE=false/) { PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_STRIPE_SECRET_KEY" => "sk_live_" + "a" * 24}), issuer) }
    expect_raises(ArgumentError, /must be a Stripe secret/) { PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_STRIPE_SECRET_KEY" => "pk_test_" + "a" * 24}), issuer) }
  end

  it "refuses an issuer that is not the public origin" do
    expect_raises(ArgumentError, /JOOBQUI_AUTH_ISSUER must equal JOOBQUI_PUBLIC_ORIGIN/) { PL::L::BillingConfiguration.from_env(base, "https://joobqui-control-plane.onrender.com") }
    PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_PUBLIC_ORIGIN" => "https://APP.joobq.io/"}), issuer).origin.should eq("https://app.joobq.io")
  end

  it "reads all five plan prices and refuses a price used twice, naming the variables" do
    all = base.merge({
      "JOOBQUI_STRIPE_ENTERPRISE_YEARLY_PRICE"            => "price_entyearly1",
      "JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_MONTHLY_PRICE" => "price_extramonthly1",
      "JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_YEARLY_PRICE"  => "price_extrayearly1",
    })
    PL::L::BillingConfiguration.from_env(all, issuer).prices.keys.should eq(PL::L::Plan::KEYS.sort_by { |k| %w[pro_monthly pro_yearly enterprise_yearly pro_extra_deployment_monthly pro_extra_deployment_yearly].index(k).not_nil! })
    expect_raises(ArgumentError, /ENTERPRISE_YEARLY_PRICE must differ from JOOBQUI_STRIPE_PRO_MONTHLY_PRICE/) { PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_STRIPE_ENTERPRISE_YEARLY_PRICE" => "price_promonthly1"}), issuer) }
    expect_raises(ArgumentError, /PRO_YEARLY_PRICE must be a Stripe price id/) { PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_STRIPE_PRO_YEARLY_PRICE" => "not-a-price"}), issuer) }
  end

  it "needs a base price and refuses an add-on whose billing interval has no base price" do
    expect_raises(ArgumentError, /at least one of JOOBQUI_STRIPE_PRO_MONTHLY_PRICE/) do
      PL::L::BillingConfiguration.from_env(base.reject("JOOBQUI_STRIPE_PRO_MONTHLY_PRICE", "JOOBQUI_STRIPE_PRO_YEARLY_PRICE").merge({"JOOBQUI_STRIPE_STARTER_PRICE" => "price_old1"}), issuer)
    end
    only_monthly = base.reject("JOOBQUI_STRIPE_PRO_YEARLY_PRICE")
    expect_raises(ArgumentError, /PRO_EXTRA_DEPLOYMENT_YEARLY_PRICE needs JOOBQUI_STRIPE_PRO_YEARLY_PRICE/) do
      PL::L::BillingConfiguration.from_env(only_monthly.merge({"JOOBQUI_STRIPE_PRO_EXTRA_DEPLOYMENT_YEARLY_PRICE" => "price_extrayearly1"}), issuer)
    end
    PL::L::BillingConfiguration.from_env(only_monthly, issuer).prices.keys.should eq(%w[pro_monthly])
  end

  it "ignores Stripe variables that are present but empty (Render sync: false not filled in)" do
    PL::L::BillingConfiguration.configured?({"JOOBQUI_STRIPE_SECRET_KEY" => "", "JOOBQUI_STRIPE_PRO_MONTHLY_PRICE" => ""}).should be_false
    PL::L::BillingConfiguration.configured?({"JOOBQUI_STRIPE_PRO_MONTHLY_PRICE" => "price_x"}).should be_true
  end

  it "counts a caller that rotates the first X-Forwarded-For entry as one client" do
    context = ->(value : String) do
      request = HTTP::Request.new("POST", "/auth/login")
      request.headers["X-Forwarded-For"] = value
      request.remote_address = Socket::IPAddress.new("10.0.0.9", 443)
      HTTP::Server::Context.new(request, HTTP::Server::Response.new(IO::Memory.new))
    end
    saved = PL::CP::ClientAddress.header
    begin
      PL::CP::ClientAddress.header = "X-Forwarded-For"
      PL::CP::ClientAddress.of(context.call("1.2.3.4, 203.0.113.50")).should eq("203.0.113.50")
      buckets = Hash(String, Int32).new(0)
      301.times { |i| buckets[PL::CP::ClientAddress.of(context.call("198.51.#{i // 200}.#{i % 200 + 1}, 203.0.113.50"))] += 1 }
      buckets.should eq({"203.0.113.50" => 301}) # one bucket: the sign-in limit of 300 per 5 minutes stops the 301st
    ensure
      PL::CP::ClientAddress.header = saved
    end
  end

  it "keys rate limits on the proxy's client header only when it holds an address" do
    context = ->(value : String?) do
      request = HTTP::Request.new("POST", "/auth/signup")
      request.headers["True-Client-IP"] = value if value
      request.remote_address = Socket::IPAddress.new("10.0.0.9", 443)
      HTTP::Server::Context.new(request, HTTP::Server::Response.new(IO::Memory.new))
    end
    saved = PL::CP::ClientAddress.header
    begin
      PL::CP::ClientAddress.header = nil
      PL::CP::ClientAddress.of(context.call("203.0.113.7")).should eq("10.0.0.9")
      PL::CP::ClientAddress.header = "True-Client-IP"
      PL::CP::ClientAddress.of(context.call("203.0.113.7")).should eq("203.0.113.7")
      PL::CP::ClientAddress.of(context.call("203.0.113.7, 10.1.1.1")).should eq("10.0.0.9") # a list in a one-address header is not believed
      PL::CP::ClientAddress.of(context.call("not-an-address")).should eq("10.0.0.9")
      PL::CP::ClientAddress.of(context.call(nil)).should eq("10.0.0.9")
    ensure
      PL::CP::ClientAddress.header = saved
    end
  end

  it "bounds the grace period" do
    expect_raises(ArgumentError, /GRACE_DAYS/) { PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_BILLING_GRACE_DAYS" => "31"}), issuer) }
    PL::L::BillingConfiguration.from_env(base.merge({"JOOBQUI_BILLING_GRACE_DAYS" => "0"}), issuer).grace_days.should eq(0)
  end
end

describe "Stripe paid evidence and webhook authenticity" do
  it "takes an invoice the customer's credit balance paid in full as paid evidence, and one for nothing as none" do
    credited = -> do
      value = PL.subscription
      invoice = value["latest_invoice"].as_h
      invoice.delete("charge") # nothing was charged: credit covered it
      invoice["amount_paid"] = JSON::Any.new(0_i64)
      invoice["amount_due"] = JSON::Any.new(0_i64)
      invoice["total"] = JSON::Any.new(2000_i64)
      value
    end
    http = PL::HTTP.new(credited.call)
    gateway = PL::L::StripeGateway.new(http, {"pro_monthly" => "price_selfhost"}, "https://console.example", false)
    evidence = gateway.subscription("sub_paid")
    {evidence.eligible, evidence.tier, evidence.arrears_since}.should eq({true, "pro", nil})

    # An invoice for nothing (a 100% discount) licenses nothing: only credit for a real amount counts.
    http.value = credited.call
    http.value["latest_invoice"].as_h["total"] = JSON::Any.new(0_i64)
    gateway.subscription("sub_paid").eligible.should be_false
    # Something is still owed, or Stripe does not call it paid.
    http.value = credited.call
    http.value["latest_invoice"].as_h["amount_due"] = JSON::Any.new(500_i64)
    gateway.subscription("sub_paid").eligible.should be_false
    http.value = credited.call
    http.value["latest_invoice"].as_h["status"] = JSON::Any.new("open")
    gateway.subscription("sub_paid").eligible.should be_false
    http.value = credited.call
    http.value["latest_invoice"].as_h["paid"] = JSON::Any.new(false)
    gateway.subscription("sub_paid").eligible.should be_false
    # The credit must cover the licensed plan for the current period, on an active subscription of this mode.
    http.value = credited.call
    http.value["latest_invoice"]["lines"]["data"][0]["period"].as_h["end"] = JSON::Any.new(1_i64)
    gateway.subscription("sub_paid").eligible.should be_false
    http.value = credited.call
    http.value.as_h["status"] = JSON::Any.new("canceled")
    gateway.subscription("sub_paid").eligible.should be_false
    http.value = credited.call
    PL::L::StripeGateway.new(http, {"pro_monthly" => "price_selfhost"}, "https://console.example", true).subscription("sub_paid").eligible.should be_false
  end

  it "requires paid, undisputed, unrefunded card evidence for the configured price and period" do
    http = PL::HTTP.new(PL.subscription)
    gateway = PL::L::StripeGateway.new(http, {"pro_monthly" => "price_selfhost"}, "https://console.example", false)
    gateway.subscription("sub_paid").eligible.should be_true
    %w[trialing past_due canceled incomplete].each do |state|
      http.value = PL.subscription
      http.value.as_h["status"] = JSON::Any.new(state)
      gateway.subscription("sub_paid").eligible.should be_false
    end
    ["refunded", "disputed"].each do |flag|
      http.value = PL.subscription
      http.value["latest_invoice"]["charge"].as_h[flag] = JSON::Any.new(true)
      gateway.subscription("sub_paid").eligible.should be_false
    end
    http.value = PL.subscription
    http.value["latest_invoice"].as_h["amount_paid"] = JSON::Any.new(0_i64)
    gateway.subscription("sub_paid").eligible.should be_false
    http.value = PL.subscription
    http.value["items"]["data"][0]["price"].as_h["id"] = JSON::Any.new("price_other")
    gateway.subscription("sub_paid").eligible.should be_false
    http.value = PL.subscription
    http.value["latest_invoice"]["lines"]["data"][0]["period"].as_h["end"] = JSON::Any.new(1_i64)
    gateway.subscription("sub_paid").eligible.should be_false
    http.value = PL.subscription
    live = PL::L::StripeGateway.new(http, {"pro_monthly" => "price_selfhost"}, "https://console.example", true)
    live.subscription("sub_paid").eligible.should be_false
  end

  it "reports an uncharged renewal invoice of an active subscription as renewing from the period start" do
    http = PL::HTTP.new(PL.subscription)
    gateway = PL::L::StripeGateway.new(http, {"pro_monthly" => "price_selfhost"}, "https://console.example", false)
    gateway.subscription("sub_paid").renewal_since.should be_nil
    %w[draft open].each do |status|
      http.value = PL.subscription
      http.value.as_h["current_period_start"] = JSON::Any.new((Time.utc - 1.hour).to_unix)
      invoice = http.value["latest_invoice"].as_h
      invoice.delete("charge")
      invoice["status"] = JSON::Any.new(status)
      invoice["paid"] = JSON::Any.new(false)
      evidence = gateway.subscription("sub_paid")
      evidence.eligible.should be_false
      evidence.arrears_since.should be_nil
      evidence.renewal_since.not_nil!.to_unix.should eq(http.value["current_period_start"].as_i64)
    end
    # Not for a void or uncollectible invoice, and not in the other Stripe mode.
    http.value = PL.subscription
    http.value["latest_invoice"].as_h.delete("charge")
    http.value["latest_invoice"].as_h["status"] = JSON::Any.new("void")
    http.value["latest_invoice"].as_h["paid"] = JSON::Any.new(false)
    gateway.subscription("sub_paid").renewal_since.should be_nil
    http.value["latest_invoice"].as_h["status"] = JSON::Any.new("open")
    PL::L::StripeGateway.new(http, {"pro_monthly" => "price_selfhost"}, "https://console.example", true).subscription("sub_paid").renewal_since.should be_nil
  end

  it "reports a failed renewal as arrears from the period start, but not a refunded or disputed one" do
    http = PL::HTTP.new(PL.past_due_subscription)
    gateway = PL::L::StripeGateway.new(http, {"pro_monthly" => "price_selfhost"}, "https://console.example", false)
    evidence = gateway.subscription("sub_paid")
    evidence.eligible.should be_false
    evidence.arrears_since.not_nil!.to_unix.should eq(http.value["current_period_start"].as_i64)
    %w[refunded disputed].each do |flag|
      http.value = PL.past_due_subscription
      http.value["latest_invoice"]["charge"].as_h[flag] = JSON::Any.new(true)
      gateway.subscription("sub_paid").arrears_since.should be_nil
    end
    http.value = PL.past_due_subscription
    http.value["latest_invoice"].as_h.delete("charge")
    gateway.subscription("sub_paid").arrears_since.should_not be_nil
    gateway.subscription("sub_paid").eligible.should be_false
    http.value = PL.subscription
    gateway.subscription("sub_paid").arrears_since.should be_nil
  end

  describe "subscriptions with yearly plans and extra-deployment items" do
    prices = {"pro_monthly" => "price_promonthly1", "pro_yearly" => "price_proyearly1", "enterprise_yearly" => "price_entyearly1", "pro_extra_deployment_monthly" => "price_extramonthly1", "pro_extra_deployment_yearly" => "price_extrayearly1"}
    item = ->(price : String, quantity : Int32) { JSON.parse({price: {id: price}, quantity: quantity}.to_json) }
    # The paid invoice covers the same prices the subscription's items name, for the whole period.
    with_items = ->(value : JSON::Any, items : Array(JSON::Any)) do
      value.as_h["items"] = JSON::Any.new({"data" => JSON::Any.new(items)})
      lines = items.compact_map { |entry| entry["price"]?.try { |price| JSON.parse({price: price, period: {end: value["current_period_end"]}}.to_json) } }
      value["latest_invoice"].as_h["lines"] = JSON::Any.new({"data" => JSON::Any.new(lines)})
      value
    end
    evidence = ->(value : JSON::Any) { PL::L::StripeGateway.new(PL::HTTP.new(value), prices, "https://console.example", false).subscription("sub_paid") }

    it "licenses a monthly or a yearly Pro subscription as tier pro" do
      %w[price_promonthly1 price_proyearly1].each do |price|
        paid = evidence.call(with_items.call(PL.subscription, [item.call(price, 1)]))
        {paid.eligible, paid.tier}.should eq({true, "pro"})
      end
    end

    it "does not license a plan the paid invoice did not cover" do
      # Pro yearly was paid; a portal plan switch left the subscription on Enterprise yearly (same interval, so the period and
      # the paid invoice stayed): no Enterprise limits for a Pro payment.
      switched = with_items.call(PL.subscription, [item.call("price_entyearly1", 1)])
      switched["latest_invoice"]["lines"]["data"].as_a.first.as_h["price"] = JSON.parse({id: "price_proyearly1"}.to_json)
      paid = evidence.call(switched)
      {paid.eligible, paid.tier}.should eq({false, "pro"})

      # The same when the paid line names no price at all.
      unnamed = with_items.call(PL.subscription, [item.call("price_entyearly1", 1)])
      unnamed["latest_invoice"]["lines"]["data"].as_a.first.as_h.delete("price")
      evidence.call(unnamed).eligible.should be_false

      # An invoice that covers the plan the subscription is on still licenses it, with that tier.
      covered = evidence.call(with_items.call(PL.subscription, [item.call("price_entyearly1", 1)]))
      {covered.eligible, covered.tier}.should eq({true, "enterprise"})
    end

    it "keeps a subscription licensed when extra-deployment items ride on it, in either order" do
      with_extra = with_items.call(PL.subscription, [item.call("price_promonthly1", 1), item.call("price_extramonthly1", 3)])
      {evidence.call(with_extra).eligible, evidence.call(with_extra).tier}.should eq({true, "pro"})
      yearly = with_items.call(PL.subscription, [item.call("price_extrayearly1", 1), item.call("price_proyearly1", 1)])
      evidence.call(yearly).eligible.should be_true
    end

    it "licenses Enterprise yearly as tier enterprise, and reports Pro for what licenses nothing" do
      enterprise = evidence.call(with_items.call(PL.subscription, [item.call("price_entyearly1", 1)]))
      {enterprise.eligible, enterprise.tier}.should eq({true, "enterprise"})
      nothing = evidence.call(with_items.call(PL.subscription, [item.call("price_unknown1", 1)]))
      {nothing.eligible, nothing.tier}.should eq({false, "pro"})
    end

    it "reports the add-on quantity of a licensed subscription: the sum of its add-on items, 0 without one" do
      evidence.call(with_items.call(PL.subscription, [item.call("price_promonthly1", 1)])).add_on_quantity.should eq(0)
      evidence.call(with_items.call(PL.subscription, [item.call("price_promonthly1", 1), item.call("price_extramonthly1", 3)])).add_on_quantity.should eq(3)
      yearly = evidence.call(with_items.call(PL.subscription, [item.call("price_extrayearly1", 2), item.call("price_proyearly1", 1)]))
      {yearly.eligible, yearly.add_on_quantity}.should eq({true, 2})
      summed = evidence.call(with_items.call(PL.subscription, [item.call("price_promonthly1", 1), item.call("price_extramonthly1", 2), item.call("price_extramonthly1", 3)]))
      {summed.eligible, summed.add_on_quantity}.should eq({true, 5})
    end

    it "keeps a Pro subscription with add-ons above the cap of three licensed, and reports their quantity" do
      over = evidence.call(with_items.call(PL.subscription, [item.call("price_promonthly1", 1), item.call("price_extramonthly1", 4)]))
      {over.eligible, over.tier, over.add_on_quantity}.should eq({true, "pro", 4})
      edge = evidence.call(with_items.call(PL.subscription, [item.call("price_promonthly1", 1), item.call("price_extramonthly1", 100)]))
      {edge.eligible, edge.tier, edge.add_on_quantity}.should eq({true, "pro", 100})
      beyond = evidence.call(with_items.call(PL.subscription, [item.call("price_promonthly1", 1), item.call("price_extramonthly1", 101)]))
      beyond.eligible.should be_false
    end

    it "licenses nothing when the items are not exactly one base plan at quantity 1 plus known add-ons of its interval" do
      [
        [item.call("price_extramonthly1", 1)],                                      # an add-on alone
        [item.call("price_promonthly1", 1), item.call("price_unknown1", 1)],        # an unknown item
        [item.call("price_promonthly1", 1), item.call("price_proyearly1", 1)],      # two base plans
        [item.call("price_promonthly1", 2)],                                        # base plan at quantity 2
        [item.call("price_promonthly1", 1), item.call("price_extrayearly1", 1)],    # add-on of another interval
        [item.call("price_promonthly1", 1), item.call("price_extramonthly1", 0)],   # add-on at quantity 0
        [item.call("price_promonthly1", 1), item.call("price_extramonthly1", 101)], # add-on beyond the limit
        [item.call("price_promonthly1", 0)],                                        # base plan at quantity 0
        [JSON.parse(%({"price":{"id":"price_promonthly1"}}))],                      # no quantity (metered)
        [JSON.parse(%({"price":{"id":"price_promonthly1"},"quantity":null}))],      # null quantity
        [JSON.parse(%({"quantity":1}))],                                            # no price
        [] of JSON::Any,
      ].each do |items|
        evidence.call(with_items.call(PL.subscription, items)).eligible.should be_false
      end
      evidence.call(JSON.parse(%({"id":"sub_paid","customer":"cus_paid","status":"active","livemode":false,"current_period_end":#{(Time.utc + 30.days).to_unix}}))).eligible.should be_false
    end

    it "licenses nothing when Stripe did not send the whole item list" do
      value = with_items.call(PL.subscription, [item.call("price_promonthly1", 1)])
      evidence.call(value).eligible.should be_true
      value["items"].as_h["has_more"] = JSON::Any.new(true)
      evidence.call(value).eligible.should be_false
    end

    it "still refuses a refunded, disputed, cancelled, incomplete, trialing, other-mode or unpaid-invoice subscription that carries an add-on" do
      items = [item.call("price_promonthly1", 1), item.call("price_extramonthly1", 1)]
      %w[refunded disputed].each do |flag|
        value = with_items.call(PL.subscription, items)
        value["latest_invoice"]["charge"].as_h[flag] = JSON::Any.new(true)
        evidence.call(value).eligible.should be_false
      end
      %w[canceled incomplete trialing].each do |status|
        value = with_items.call(PL.subscription, items)
        value.as_h["status"] = JSON::Any.new(status)
        evidence.call(value).eligible.should be_false
      end
      value = with_items.call(PL.subscription, items)
      value.as_h["livemode"] = JSON::Any.new(true)
      evidence.call(value).eligible.should be_false
      value = with_items.call(PL.subscription, items)
      value["latest_invoice"].as_h["paid"] = JSON::Any.new(false)
      evidence.call(value).eligible.should be_false
    end

    it "counts the grace period of a failed yearly renewal, with or without an add-on, from the period start" do
      [[item.call("price_proyearly1", 1)], [item.call("price_proyearly1", 1), item.call("price_extrayearly1", 2)]].each do |items|
        value = with_items.call(PL.past_due_subscription, items)
        late = evidence.call(value)
        late.eligible.should be_false
        late.arrears_since.not_nil!.to_unix.should eq(value["current_period_start"].as_i64)
      end
      refused = with_items.call(PL.past_due_subscription, [item.call("price_proyearly1", 1), item.call("price_unknown1", 1)])
      evidence.call(refused).arrears_since.should be_nil
      # The same refusals hold on the failed invoice without a charge, and on an uncharged renewal.
      odd = [item.call("price_promonthly1", 1), item.call("price_extrayearly1", 1)]
      no_charge = with_items.call(PL.past_due_subscription, odd)
      no_charge["latest_invoice"].as_h.delete("charge")
      evidence.call(no_charge).arrears_since.should be_nil
      renewing = with_items.call(PL.subscription, odd)
      renewing.as_h["current_period_start"] = JSON::Any.new((Time.utc - 1.hour).to_unix)
      renewing["latest_invoice"].as_h.delete("charge")
      renewing["latest_invoice"].as_h["status"] = JSON::Any.new("open")
      renewing["latest_invoice"].as_h["paid"] = JSON::Any.new(false)
      evidence.call(renewing).renewal_since.should be_nil
      refunded = with_items.call(PL.past_due_subscription, [item.call("price_proyearly1", 1), item.call("price_extrayearly1", 1)])
      refunded["latest_invoice"]["charge"].as_h["refunded"] = JSON::Any.new(true)
      evidence.call(refunded).arrears_since.should be_nil
      # No charge at all on the failed invoice: same answer.
      uncharged = with_items.call(PL.past_due_subscription, [item.call("price_promonthly1", 1), item.call("price_extramonthly1", 1)])
      uncharged["latest_invoice"].as_h.delete("charge")
      evidence.call(uncharged).arrears_since.should_not be_nil
    end

    it "reports an uncharged renewal of a subscription with an add-on as renewing" do
      value = with_items.call(PL.subscription, [item.call("price_proyearly1", 1), item.call("price_extrayearly1", 1)])
      value.as_h["current_period_start"] = JSON::Any.new((Time.utc - 1.hour).to_unix)
      invoice = value["latest_invoice"].as_h
      invoice.delete("charge")
      invoice["status"] = JSON::Any.new("open")
      invoice["paid"] = JSON::Any.new(false)
      evidence.call(value).renewal_since.should_not be_nil
      value.as_h["items"] = JSON::Any.new({"data" => JSON::Any.new([item.call("price_proyearly1", 1), item.call("price_unknown1", 1)])})
      evidence.call(value).renewal_since.should be_nil
    end
  end

  it "checks Stripe signatures, timestamp bounds and rotated signature entries" do
    secret = "whsec_" + "x" * 32
    now = Time.utc
    verifier = PL::L::StripeSignature.new(secret, -> { now })
    body = %({"id":"evt_test","type":"invoice.paid","data":{"object":{}}})
    signature = OpenSSL::HMAC.hexdigest(:sha256, secret, "#{now.to_unix}.#{body}")
    verifier.verify(body, "t=#{now.to_unix},v1=#{"0" * 64},v1=#{signature}")["id"].as_s.should eq("evt_test")
    expect_raises(PL::L::Failure) { verifier.verify(body + " ", "t=#{now.to_unix},v1=#{signature}") }
    expect_raises(PL::L::Failure) { verifier.verify(body, "t=#{now.to_unix - 301},v1=#{signature}") }
    expect_raises(PL::L::Failure) { verifier.verify(body, "t=#{now.to_unix},t=#{now.to_unix},v1=#{signature}") }
  end
end

if url = ENV["CONTROL_TEST_DATABASE_URL"]?
  ENV["JOOBQUI_ENCRYPTION_KEYS"] = "test:#{Base64.strict_encode(Bytes.new(32, 7_u8))}"
  ENV["DATABASE_URL"] = url
  ENV["JOOBQUI_METRICS_TOKEN"] = "m" * 32
  describe "Paid deployments and SaaS authorization against PostgreSQL" do
    before_all { JoobQUI::Api::Background.inline = true }
    after_all { JoobQUI::Api::Background.inline = false }
    db = DB.open(url + (url.includes?('?') ? "&" : "?") + "max_pool_size=12")
    PL::CP::Migrations.run(db)
    state = PL::CP::PostgresControlState.new(db)
    org = state.organizations.create("license-#{UUID.random}", "Licensed organization")
    other = state.organizations.create("license-other-#{UUID.random}", "Other organization")
    password = "shared-SaaS-password-0123456789"
    account = db.query_one("INSERT INTO accounts(email,username,password_hash,active) VALUES ($1,'license-user',$2,true) RETURNING id", "#{UUID.random}@example.test", Crypto::Bcrypt::Password.create(password).to_s, as: Int64)
    state.organizations.grant(org.id, account, PL::T::Role::Admin)
    principal = PL::CP::Principal.new(org.id, account, PL::T::Role::Admin, organization_locked: false)
    actor = PL::L::Actor.new(org.id, account, "admin")
    viewer = actor.copy_with(role: "viewer")
    ledger = PL::L::Ledger.new(db)
    gateway = PL::Gateway.new
    gateway.customer_id = "cus_#{UUID.random.to_s.delete('-')}"
    gateway.subscription_id = "sub_#{UUID.random.to_s.delete('-')}"
    billing = PL::L::Billing.new(ledger, gateway)
    browser = PL::CP::PostgresBrowserSessions.new(db).issue(principal, PL::CP::PostgresSessions.new(db).issue(account))
    limiter = PL::FakeLimiter.new
    directory = PL::CP::ConsoleDirectory.new(PL::CP::PostgresOrganizationsReader.new(db))
    Spec.after_suite { db.close }

    it "acknowledges a refund event that names no customer, so Stripe stops retrying it" do
      # A guest payment has no customer: failing it (400) makes Stripe retry for days and finally disable the endpoint.
      event = JSON.parse({id: "evt_#{UUID.random.to_s.delete('-')}", type: "charge.refunded", data: {object: {refunded: true, customer: nil}}}.to_json)
      billing.event(event)
      ledger.event_seen?(event["id"].as_s).should be_true
    end

    describe "the Terms consent Checkout reports (#124)" do
      session_event = ->(customer : String?, consent : String?, version : String?, email : String?) do
        session = {
          customer:         customer,
          consent:          consent ? {terms_of_service: consent} : nil,
          metadata:         version ? {joobqui_terms_version: version} : {} of String => String,
          customer_details: {email: email},
        }
        JSON.parse({id: "evt_#{UUID.random.to_s.delete('-')}", type: "checkout.session.completed", data: {object: session}}.to_json)
      end
      completed = ->(customer : String?, consent : String?) { session_event.call(customer, consent, PL::CP::TERMS_VERSION, "Buyer@Example.test") }
      versioned = ->(customer : String?, version : String?) { session_event.call(customer, "accepted", version, "Buyer@Example.test") }
      accepted = ->(buyer : UUID) do
        db.query_all("SELECT terms_version, context, email, account_id FROM terms_acceptances WHERE organization_id=$1 ORDER BY terms_version", buyer, as: {String, String, String?, Int64?})
      end
      buyer_of = -> do
        buyer = state.organizations.create("terms-buyer-#{UUID.random}", "Terms buyer").id
        customer = "cus_#{UUID.random.to_s.delete('-')}"
        ledger.attach_customer(buyer, customer)
        {buyer, customer}
      end

      it "records the acceptance Stripe reports for the organization's customer, once, and audits it" do
        buyer, customer = buyer_of.call
        event = completed.call(customer, "accepted")
        billing.event(event)
        accepted.call(buyer).should eq([{PL::CP::TERMS_VERSION, "checkout", "buyer@example.test", nil}])
        db.query_all("SELECT actor FROM control_audit WHERE organization_id=$1 AND action='terms.accept'", buyer, as: String).should eq(["stripe"])
        ledger.event_seen?(event["id"].as_s).should be_true
        billing.event(event)
        billing.event(completed.call(customer, "accepted"))
        accepted.call(buyer).size.should eq(1)
      end

      it "records the version the customer saw, which may be older than the current one" do
        buyer, customer = buyer_of.call
        billing.event(versioned.call(customer, "2026-01-01"))
        billing.event(completed.call(customer, "accepted"))
        accepted.call(buyer).map(&.[0]).should eq(["2026-01-01", PL::CP::TERMS_VERSION])
      end

      it "records nothing without the consent, for an unknown customer or for a version that is not one, and still takes the event" do
        buyer, customer = buyer_of.call
        [completed.call(customer, nil), completed.call(customer, "declined"), versioned.call(customer, nil),
         versioned.call(customer, "not a version"), versioned.call(customer, "9" * 41),
         completed.call(nil, "accepted"), completed.call("cus_nobody#{UUID.random.to_s.delete('-')}", "accepted")].each do |event|
          billing.event(event)
          ledger.event_seen?(event["id"].as_s).should be_true
        end
        accepted.call(buyer).should be_empty
      end

      it "leaves the licence as it was" do
        buyer, customer = buyer_of.call
        before = {ledger.status(buyer), ledger.eligible?(buyer)}
        billing.event(completed.call(customer, "accepted"))
        {ledger.status(buyer), ledger.eligible?(buyer)}.should eq(before)
      end
    end

    it "denies unpaid organizations and viewers, and binds client credentials to one organization" do
      expect_raises(PL::L::Failure, "paid_license_required") { ledger.register(actor, "https://queues.example") }
      expect_raises(PL::L::Failure, "admin_required") { ledger.register(viewer, "https://queues.example") }
      ledger.attach_customer(org.id, gateway.customer_id)
      ledger.update(gateway.subscription(gateway.subscription_id))
      target, secret, smart_token = ledger.register(actor, "https://queues.example")
      smart_token.should start_with("jq_lic_")
      ledger.identity_runtime.clients.authorized?(target.id.to_s, secret).should be_true
      http_app = Azu::App.new
      http_app.router.mount_authly
      http_client = Azu::Testing::Client.new(http_app, [PL::CP::ApiBoundary.new] of HTTP::Handler)
      begin
        verifier = Random::Secure.urlsafe_base64(48)
        challenge = Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false)
        callback = ledger.authorize_oidc(actor, target.id, browser, challenge, Random::Secure.urlsafe_base64(32), target.callback, "selfhost:operate", "")
        headers = HTTP::Headers{"Authorization" => "Basic #{Base64.strict_encode("#{target.id}:#{secret}")}", "Content-Type" => "application/x-www-form-urlencoded"}
        params = URI::Params{"grant_type" => "authorization_code", "code" => URI.parse(callback).query_params["code"], "code_verifier" => verifier, "redirect_uri" => target.callback}
        granted = http_client.post("/oauth/token", headers: headers, body: params.to_s)
        granted.status_code.should eq(200)
        access = JSON.parse(granted.body)["access_token"].as_s
        inspection = http_client.post("/oauth/introspect", headers: headers, body: URI::Params{"token" => access, "nonce" => Random::Secure.urlsafe_base64(32)}.to_s)
        JSON.parse(inspection.body)["identity"]["organization_id"].as_s.should eq(org.id.to_s)
        JSON.parse(inspection.body)["active"].as_bool.should be_true
        replayed = http_client.post("/oauth/token", headers: headers, body: params.to_s)
        replayed.status_code.should eq(400)
        JSON.parse(replayed.body)["error"].as_s.should eq("invalid_grant")
        http_client.post("/oauth/revoke", headers: headers, body: URI::Params{"token" => access, "nonce" => Random::Secure.urlsafe_base64(32)}.to_s).status_code.should eq(200)
        revoked = http_client.post("/oauth/introspect", headers: headers, body: URI::Params{"token" => access, "nonce" => Random::Secure.urlsafe_base64(32)}.to_s)
        JSON.parse(revoked.body)["active"].as_bool.should be_false
      ensure
        http_client.close
      end

      ledger.identity_runtime.clients.authorized?(target.id.to_s, "b" * 64).should be_false
      expect_raises(PL::L::Failure, "deployment_not_found") { ledger.deployment(actor.copy_with(organization_id: other.id), target.id) }
      expect_raises(PL::L::Failure, "organization_credential_required") { ledger.deployment(actor.copy_with(restricted: true), target.id) }
      %w[http://queues.example https://user:pass@queues.example https://queues.example/path https://queues.example?x=1].each do |origin|
        expect_raises(PL::L::Failure) { PL::L.origin(origin) }
      end
    end

    it "handles heartbeat telemetry updates and renewed token issuance" do
      target = ledger.deployments(org.id).first

      # Rotate secret so we have plaintext secret
      _rotated, new_secret, new_token = ledger.rotate_secret(actor, target.id)
      new_token.should start_with("jq_lic_")

      # Successful heartbeat
      hb = ledger.heartbeat(target.id, new_secret, target.origin, 8, "2.1.0")
      hb.status.should eq("active")
      hb.license_key.not_nil!.should start_with("jq_lic_")
      hb.tier.should eq("pro")
      hb.max_users.should eq(0)

      # Check database telemetry
      dep = ledger.deployment(actor, target.id)
      dep.reported_users.should eq(8)
      dep.reported_version.should eq("2.1.0")
      dep.last_heartbeat_at.should_not be_nil

      # Invalid secret fails heartbeat
      expect_raises(PL::L::Failure, "unauthorized") do
        ledger.heartbeat(target.id, "0" * 64, target.origin, 1, "1.0.0")
      end
    end

    it "consumes an exact-callback PKCE code once and applies current membership and revocation" do
      target = ledger.deployments(org.id).first
      verifier = Random::Secure.urlsafe_base64(48)
      challenge = Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false)
      state_value = Random::Secure.urlsafe_base64(32)
      expect_raises(PL::L::Failure, "invalid_authorization_request") { ledger.authorize_oidc(actor, target.id, browser, challenge, state_value, "https://evil.example/callback", "selfhost:operate", "") }
      callback_url = ledger.authorize_oidc(actor, target.id, browser, challenge, state_value, target.callback, "selfhost:operate", "")
      code = URI.parse(callback_url).query_params["code"]
      expect_raises(Authly::Error) { ledger.identity_runtime.exchange_deployment_code(target.id.to_s, "", code, "wrong" * 12, target.callback) }
      token = JSON.parse(ledger.identity_runtime.exchange_deployment_code(target.id.to_s, "", code, verifier, target.callback))["access_token"].as_s
      expect_raises(Authly::Error) { ledger.identity_runtime.exchange_deployment_code(target.id.to_s, "", code, verifier, target.callback) }
      JSON.parse(ledger.identity_runtime.introspect_token(target.id.to_s, token))["identity"]["role"].as_s.should eq("admin")
      state.organizations.grant(org.id, account, PL::T::Role::Viewer)
      JSON.parse(ledger.identity_runtime.introspect_token(target.id.to_s, token))["identity"]["role"].as_s.should eq("viewer")
      state.organizations.grant(org.id, account, PL::T::Role::Admin)
      ledger.identity_runtime.revoke_token(target.id.to_s, token)
      JSON.parse(ledger.identity_runtime.introspect_token(target.id.to_s, token))["active"].as_bool.should be_false
    end

    it "handles duplicate and out-of-order Stripe deliveries from canonical evidence, not event status" do
      before = gateway.reads
      event = JSON.parse({id: "evt_#{UUID.random.to_s.delete('-')}", type: "customer.subscription.updated", data: {object: {customer: gateway.customer_id, id: gateway.subscription_id, status: "active"}}}.to_json)
      gateway.eligible = false
      2.times { billing.event(event) }
      gateway.reads.should eq(before + 1)
      ledger.eligible?(org.id).should be_false
      gateway.eligible = true
      event = JSON.parse({id: "evt_#{UUID.random.to_s.delete('-')}", type: "invoice.paid", data: {object: {customer: gateway.customer_id, subscription: gateway.subscription_id, paid: false}}}.to_json)
      billing.event(event)
      ledger.eligible?(org.id).should be_true
      # A stale paid event cannot grant access when canonical Stripe is past due.
      gateway.eligible = false
      billing.event(JSON.parse({id: "evt_#{UUID.random.to_s.delete('-')}", type: "invoice.paid", data: {object: {customer: gateway.customer_id, subscription: gateway.subscription_id, paid: true}}}.to_json))
      ledger.eligible?(org.id).should be_false
      gateway.eligible = true
      ledger.update(gateway.subscription(gateway.subscription_id))
    end

    it "serializes canonical reads for one customer and invalidates evidence on provider failure" do
      active = 0
      maximum = 0
      entered = ::Channel(Nil).new(2)
      release = ::Channel(Nil).new(2)
      completed = ::Channel(Exception?).new(2)
      2.times do
        spawn do
          begin
            ledger.process_event("evt_#{UUID.random.to_s.delete('-')}", gateway.customer_id, gateway.subscription_id) do |id|
              active += 1
              maximum = Math.max(maximum, active)
              entered.send(nil)
              release.receive
              active -= 1
              gateway.subscription(id)
            end
            completed.send(nil)
          rescue ex
            completed.send(ex)
          end
        end
      end
      entered.receive
      sleep 10.milliseconds
      active.should eq(1)
      release.send(nil)
      entered.receive
      release.send(nil)
      2.times { completed.receive.should be_nil }
      maximum.should eq(1)
      failed_event = "evt_#{UUID.random.to_s.delete('-')}"
      expect_raises(PL::L::Failure, "billing_unavailable") do
        ledger.process_event(failed_event, gateway.customer_id, gateway.subscription_id) { |_| raise PL::L::Failure.new(503, "billing_unavailable") }
      end
      ledger.event_seen?(failed_event).should be_false
      ledger.eligible?(org.id).should be_false
      gateway.eligible = true
      billing.refresh(org.id).should be_true
    end

    it "revokes access on deployment disable and rotates a re-registered origin" do
      target = ledger.deployments(org.id).first
      ledger.disable(actor, target.id)
      ledger.identity_runtime.clients.authorized?(target.id.to_s, "b" * 64).should be_false
      restored, secret, restored_token = ledger.register(actor, target.origin)
      restored.id.should eq(target.id)
      restored_token.should start_with("jq_lic_")
      ledger.identity_runtime.clients.authorized?(restored.id.to_s, secret).should be_true
    end

    it "supports Platform Creator features and protects manual overrides" do
      # Platform admin check
      ledger.platform_admin?(account).should be_false
      db.exec("UPDATE accounts SET platform_admin=true WHERE id=$1", account)
      ledger.platform_admin?(account).should be_true

      # Platform organizations listing
      orgs = ledger.platform_organizations
      orgs.any? { |o| o.id == org.id }.should be_true

      # Platform manual override
      override_req = PL::CP::PlatformLicenseOverrideRequest.new(
        tier: "enterprise",
        state: "active",
        max_users: 75,
        max_deployments: 12,
        sso_allowed: true,
        paid_until: Time.utc + 365.days
      )
      ledger.platform_override_license(org.id, override_req)

      row = db.query_one(
        "SELECT tier, max_users, max_deployments, sso_allowed, manual_override FROM billing_accounts WHERE organization_id=$1",
        org.id,
        as: {String, Int32, Int32, Bool, Bool}
      )
      row.should eq({"enterprise", 75, 12, true, true})

      # Stripe reconciliation does NOT overwrite manual override
      stale_event = JSON.parse({id: "evt_#{UUID.random.to_s.delete('-')}", type: "customer.subscription.updated", data: {object: {customer: gateway.customer_id, id: gateway.subscription_id, status: "past_due"}}}.to_json)
      billing.event(stale_event)
      row_protected = db.query_one(
        "SELECT tier, manual_override FROM billing_accounts WHERE organization_id=$1",
        org.id,
        as: {String, Bool}
      )
      row_protected.should eq({"enterprise", true})

      # Platform deployments listing and global disable/enable
      target = ledger.deployments(org.id).first
      deps = ledger.platform_deployments
      deps.any? { |d| d.id == target.id }.should be_true

      ledger.platform_set_deployment_disabled(target.id, true)
      ledger.deployments(org.id).find { |d| d.id == target.id }.not_nil!.disabled.should be_true

      ledger.platform_set_deployment_disabled(target.id, false)
      ledger.deployments(org.id).find { |d| d.id == target.id }.not_nil!.disabled.should be_false

      # CLI platform:grant-license execution
      cli_out = IO::Memory.new
      cli_status = PL::CP::CLI.run(["platform:grant-license", org.id.to_s, "enterprise", "180"], stdout: cli_out)
      cli_status.should eq(0)
      cli_row = db.query_one(
        "SELECT tier, max_users, max_deployments, sso_allowed, manual_override FROM billing_accounts WHERE organization_id=$1",
        org.id,
        as: {String, Int32, Int32, Bool, Bool}
      )
      cli_row.should eq({"enterprise", 0, 100, true, true})
      # The retired tiers are refused.
      PL::CP::CLI.run(["platform:grant-license", org.id.to_s, "team", "180"], stdout: IO::Memory.new, err: IO::Memory.new).should eq(1)
    end

    it "audits a checkout and a billing-portal call by the administrator who made it, and nothing for a refused one" do
      sold = state.organizations.create("audited-#{UUID.random}", "Audited")
      state.organizations.grant(sold.id, account, PL::T::Role::Admin)
      shop = PL::Gateway.new
      shop.customer_id = "cus_#{UUID.random.to_s.delete('-')}"
      shop.eligible = false
      sales = PL::L::Billing.new(ledger, shop)
      buyer = actor.copy_with(organization_id: sold.id)
      audit = -> { db.query_all("SELECT actor, action, outcome FROM control_audit WHERE organization_id=$1 AND action LIKE 'billing.%' AND actor LIKE 'account:%' ORDER BY id", sold.id, as: {String, String, String}) }

      expect_raises(PL::L::Failure, "admin_required") { sales.checkout(buyer.copy_with(role: "viewer"), "key-viewer", "pro", "monthly") }
      audit.call.should be_empty
      sales.checkout(buyer, "key-audited", "pro", "monthly")
      sales.portal(buyer)
      audit.call.should eq([{"account:#{account}", "billing.checkout", "pro_monthly"}, {"account:#{account}", "billing.portal", "opened"}])
    end

    it "keeps granted extra deployments when a Pro licence is granted again, and audits the command-line user" do
      grown = state.organizations.create("regrant-#{UUID.random}", "Regrant")
      customer = "cus_#{UUID.random.to_s.delete('-')}"
      ledger.attach_customer(grown.id, customer)
      sub = "sub_#{UUID.random.to_s.delete('-')}"
      ledger.update(PL::L::Subscription.new(customer, sub, "active", Time.utc + 30.days, true, "pro"))
      ledger.platform_set_extra_deployments(grown.id, 2, "cli:platform:spec")

      previous = ENV["USER"]?
      ENV["USER"] = "ops.alice"
      begin
        PL::CP::CLI.run(["platform:grant-license", grown.id.to_s, "pro", "30"], stdout: IO::Memory.new).should eq(0)
        PL::CP::CLI.run(["platform:pro-key-ttl", grown.id.to_s, "9"], stdout: IO::Memory.new).should eq(0)
      ensure
        previous ? (ENV["USER"] = previous) : ENV.delete("USER")
      end

      db.query_one("SELECT max_deployments FROM billing_accounts WHERE organization_id=$1", grown.id, as: Int32).should eq(PL::L::Tier::Pro.default_max_deployments + 2)
      actors = db.query_all("SELECT DISTINCT actor FROM control_audit WHERE organization_id=$1 AND action IN ('license.override', 'platform.pro_key_ttl')", grown.id, as: String)
      actors.should eq(["cli:platform:ops.alice"])
    end

    it "refuses customer self-service sign-up unless JOOBQUI_SIGNUP_POLICY is open" do
      closed = PL::CP::PasswordLogin.new(db, limiter, directory, PL::CP::PostgresBrowserSessions.new(db))
      closed.signup_open?.should be_false
      mailer = PL::CapturingMailer.new
      policy_closed = PL::CP::IdentityRecovery.new(db, ledger.identity_runtime, limiter, {} of String => String, mailer: mailer)
      closed_with_recovery = PL::CP::PasswordLogin.new(db, limiter, directory, PL::CP::PostgresBrowserSessions.new(db), nil, policy_closed)
      closed_with_recovery.signup_open?.should be_false
      email = "closed-cust-#{UUID.random}@example.test"
      [closed, closed_with_recovery].each do |login|
        expect_raises(PL::CP::ApiFailure, "sign_up_closed") do
          login.signup(email, "custuser", "StrongSecretPassw0rd!", "Closed Company", nil, "127.0.0.1", accept_terms: true)
        end
      end
      db.query_one("SELECT count(*) FROM accounts WHERE email=$1", email, as: Int64).should eq(0)
      mailer.sent.should be_empty

      app = Azu::App.new
      PL::CP.register_api(app)
      app.routes { endpoint PL::CP::CustomerSignUpEndpoint.new(closed) }
      client = Azu::Testing::Client.new(app, [PL::CP::ApiBoundary.new] of HTTP::Handler)
      response = client.post("/auth/signup", body: {email: email, username: "custuser", password: "StrongSecretPassw0rd!", organization_name: "Closed Company", accept_terms: true}.to_json, headers: HTTP::Headers{"Content-Type" => "application/json", "X-Requested-With" => "joobqui"})
      response.status_code.should eq(403)
      JSON.parse(response.body)["error"]["code"].as_s.should eq("sign_up_closed")
      db.query_one("SELECT count(*) FROM accounts WHERE email=$1", email, as: Int64).should eq(0)
    end

    it "names the configured postal address in the footer of the verification mail" do
      mailer = PL::CapturingMailer.new
      address = "JoobQ LLC, PO Box 100, Jersey City, NJ 07302"
      recovery = PL::CP::IdentityRecovery.new(db, ledger.identity_runtime, limiter, {"JOOBQUI_SIGNUP_POLICY" => "open", "JOOBQUI_MAIL_POSTAL_ADDRESS" => address}, mailer: mailer)
      login = PL::CP::PasswordLogin.new(db, limiter, directory, PL::CP::PostgresBrowserSessions.new(db), nil, recovery)
      login.signup("postal-#{UUID.random}@example.test", "postaluser", "StrongSecretPassw0rd!", "Postal Company", nil, "127.0.0.1", accept_terms: true)
      mailer.sent.size.should eq(1)
      mailer.sent.first[2].should contain(address)
    end

    it "signs up an unverified account with no billing row, mails the link, and lets it in only once verified" do
      mailer = PL::CapturingMailer.new
      recovery = PL::CP::IdentityRecovery.new(db, ledger.identity_runtime, limiter, {"JOOBQUI_SIGNUP_POLICY" => "open"}, mailer: mailer)
      login = PL::CP::PasswordLogin.new(db, limiter, directory, PL::CP::PostgresBrowserSessions.new(db), nil, recovery)
      new_email = "new-cust-#{UUID.random}@example.test"
      new_password = "StrongSecretPassw0rd!"
      expect_raises(PL::CP::ApiFailure, "invalid_password") { login.signup(new_email, "custuser", "Short1!", "My New Company", nil, "127.0.0.1", accept_terms: true) }

      app = Azu::App.new
      PL::CP.register_api(app)
      app.routes { endpoint PL::CP::CustomerSignUpEndpoint.new(login) }
      client = Azu::Testing::Client.new(app, [PL::CP::ApiBoundary.new] of HTTP::Handler)
      response = client.post("/auth/signup", body: {email: new_email, username: "custuser", password: new_password, organization_name: "My New Company", accept_terms: true}.to_json, headers: HTTP::Headers{"Content-Type" => "application/json", "X-Requested-With" => "joobqui"})
      response.status_code.should eq(202)
      JSON.parse(response.body)["verification"].as_s.should eq("sent")
      response.headers["Set-Cookie"]?.to_s.should_not contain(JoobQUI::SessionCookies::CONTROL_SESSION_COOKIE)

      new_acc, verified = db.query_one("SELECT id, email_verified FROM accounts WHERE email=$1", new_email, as: {Int64, Bool})
      verified.should be_false
      new_org = db.query_one("SELECT organization_id FROM organization_memberships WHERE account_id=$1 AND role='admin'", new_acc, as: UUID)
      db.query_one("SELECT count(*) FROM billing_accounts WHERE organization_id=$1", new_org, as: Int64).should eq(0)
      ledger.status(new_org).should eq("unlicensed")
      ledger.platform_organizations.find { |o| o.id == new_org }.not_nil!.state.should eq("unlicensed")

      expect_raises(PL::CP::ApiFailure, "invalid_credentials") { login.call(new_email, new_password, nil, "127.0.0.1") }
      mailer.sent.size.should eq(1)
      to, subject, html = mailer.sent.first
      to.should eq(new_email)
      subject.should eq("Confirm your JoobQ email address")
      html.should contain("/ui/?recovery=verify#token=")
      html.should contain("Verify email address")
      mailer.texts.first.not_nil!.should contain("/ui/?recovery=verify#token=#{PL.token_in(html)}")
      # The link only completes with the password the account was made with: someone who followed it for an address a
      # stranger signed up with does not hold that password, so nothing is activated, and the link stays usable.
      expect_raises(PL::CP::ApiFailure, "verification_password_invalid") { recovery.verify(PL.token_in(html), "Not-the-password-9876!") }
      expect_raises(PL::CP::ApiFailure, "invalid_credentials") { login.call(new_email, new_password, nil, "127.0.0.1") }
      recovery.verify(PL.token_in(html), new_password)
      cookie, body = login.call(new_email, new_password, nil, "127.0.0.1")
      JSON.parse(body)["organization_id"].as_s.should eq(new_org.to_s)
      expect_raises(PL::CP::ApiFailure, "invalid_recovery_token") { recovery.verify(PL.token_in(html), new_password) }

      # An address that already has an account answers as a new one does (nothing tells the caller), makes nothing, and the
      # owner is told by mail.
      login.signup(new_email, "custuser2", new_password, "Another Company", nil, "127.0.0.1", accept_terms: true)
      db.query_one("SELECT count(*) FROM accounts WHERE email=$1", new_email, as: Int64).should eq(1)
      db.query_one("SELECT count(*) FROM organizations WHERE name=$1", "Another Company", as: Int64).should eq(0)
      mailer.sent.size.should eq(2)
      mailer.sent.last[0].should eq(new_email)
      mailer.sent.last[1].should eq("You already have a JoobQ account")
      mailer.sent.last[2].should_not contain("token=")
    end

    describe "terms acceptance at sign-up (#124)" do
      post_signup = ->(login : PL::CP::PasswordLogin, body : String) do
        app = Azu::App.new
        PL::CP.register_api(app)
        app.routes { endpoint PL::CP::CustomerSignUpEndpoint.new(login) }
        Azu::Testing::Client.new(app, [PL::CP::ApiBoundary.new] of HTTP::Handler)
          .post("/auth/signup", body: body, headers: HTTP::Headers{"Content-Type" => "application/json", "X-Requested-With" => "joobqui"})
      end

      it "refuses a sign-up that does not accept the Terms, makes nothing and mails nothing" do
        mailer = PL::CapturingMailer.new
        recovery = PL::CP::IdentityRecovery.new(db, ledger.identity_runtime, limiter, {"JOOBQUI_SIGNUP_POLICY" => "open"}, mailer: mailer)
        login = PL::CP::PasswordLogin.new(db, limiter, directory, PL::CP::PostgresBrowserSessions.new(db), nil, recovery)
        email = "no-terms-#{UUID.random}@example.test"
        expect_raises(PL::CP::ApiFailure, "terms_not_accepted") do
          login.signup(email, "custuser", "StrongSecretPassw0rd!", "No Terms Company", nil, "127.0.0.1", accept_terms: false)
        end
        {
          "missing" => {email: email, username: "custuser", password: "StrongSecretPassw0rd!", organization_name: "No Terms Company"},
          "false"   => {email: email, username: "custuser", password: "StrongSecretPassw0rd!", organization_name: "No Terms Company", accept_terms: false},
        }.each do |name, body|
          response = post_signup.call(login, body.to_json)
          response.status_code.should eq(422), "accept_terms #{name}"
          error = JSON.parse(response.body)["error"]
          error["code"].as_s.should eq("terms_not_accepted")
          error["details"]["message"].as_s.should contain("Terms of Service")
          error["details"]["message"].as_s.should contain("Privacy Policy")
        end
        post_signup.call(login, {email: email, username: "custuser", password: "StrongSecretPassw0rd!", organization_name: "No Terms Company", accept_terms: "yes"}.to_json)
          .status_code.should eq(422)
        db.query_one("SELECT count(*) FROM accounts WHERE email=$1", email, as: Int64).should eq(0)
        db.query_one("SELECT count(*) FROM organizations WHERE name='No Terms Company'", as: Int64).should eq(0)
        mailer.sent.should be_empty
      end

      it "records the acceptance with the account, in the transaction that creates it, and audits it" do
        mailer = PL::CapturingMailer.new
        recovery = PL::CP::IdentityRecovery.new(db, ledger.identity_runtime, limiter, {"JOOBQUI_SIGNUP_POLICY" => "open"}, mailer: mailer)
        login = PL::CP::PasswordLogin.new(db, limiter, directory, PL::CP::PostgresBrowserSessions.new(db), nil, recovery)
        email = "terms-#{UUID.random}@example.test"
        post_signup.call(login, {email: email, username: "custuser", password: "StrongSecretPassw0rd!", organization_name: "Terms Company", accept_terms: true}.to_json).status_code.should eq(202)
        signed_up = db.query_one("SELECT id FROM accounts WHERE email=$1", email, as: Int64)
        joined = db.query_one("SELECT organization_id FROM organization_memberships WHERE account_id=$1", signed_up, as: UUID)
        db.query_all("SELECT terms_version, context, email, account_id FROM terms_acceptances WHERE organization_id=$1", joined, as: {String, String, String?, Int64?})
          .should eq([{PL::CP::TERMS_VERSION, "signup", email, signed_up}])
        db.query_all("SELECT actor, action FROM control_audit WHERE organization_id=$1 AND action IN ('terms.accept', 'account.signup') ORDER BY action", joined, as: {String, String})
          .should eq([{"account:#{signed_up}", "account.signup"}, {"account:#{signed_up}", "terms.accept"}])
      end

      it "records nothing for an address that already has an account" do
        recovery = PL::CP::IdentityRecovery.new(db, ledger.identity_runtime, limiter, {"JOOBQUI_SIGNUP_POLICY" => "open"}, mailer: PL::CapturingMailer.new)
        login = PL::CP::PasswordLogin.new(db, limiter, directory, PL::CP::PostgresBrowserSessions.new(db), nil, recovery)
        email = "twice-#{UUID.random}@example.test"
        2.times { |i| login.signup(email, "custuser", "StrongSecretPassw0rd!", "Twice Company #{i}", nil, "127.0.0.1", accept_terms: true) }
        db.query_one("SELECT count(*) FROM terms_acceptances WHERE email=$1", email, as: Int64).should eq(1)
      end
    end

    it "does not make a caller wait for the mail, whether or not the address has an account" do
      JoobQUI::Api::Background.inline = false
      mailer = PL::SlowMailer.new
      recovery = PL::CP::IdentityRecovery.new(db, ledger.identity_runtime, limiter, {"JOOBQUI_SIGNUP_POLICY" => "open"}, mailer: mailer)
      login = PL::CP::PasswordLogin.new(db, limiter, directory, PL::CP::PostgresBrowserSessions.new(db), nil, recovery)
      known, resent = Array.new(2) { "known-#{UUID.random}@example.test" }
      {known, resent}.each { |address| login.signup(address, "knownuser", "StrongSecretPassw0rd!", "Known Company", nil, "127.0.0.2", accept_terms: true) }
      timed = ->(work : ->) { started = Time.instant; work.call; Time.instant - started }
      {
        "sign-up, new address"      => -> { login.signup("new-#{UUID.random}@example.test", "newuser", "StrongSecretPassw0rd!", "New Company", nil, "127.0.0.3", accept_terms: true) },
        "sign-up, existing address" => -> { login.signup(known, "again", "StrongSecretPassw0rd!", "Again Company", nil, "127.0.0.4", accept_terms: true) },
        "resend, existing address"  => -> { recovery.request_link(resent, "reset") },
        "resend, unknown address"   => -> { recovery.request_link("nobody-#{UUID.random}@example.test", "reset") },
      }.each do |name, work|
        timed.call(work).should be < 2.seconds, "#{name} waited for the mail" # the mail takes 3 s; signing up itself hashes a password
      end
    ensure
      JoobQUI::Api::Background.inline = true
    end

    it "mails a reset link to an unverified account, and using it sets the password and verifies the email" do
      mailer = PL::CapturingMailer.new
      recovery = PL::CP::IdentityRecovery.new(db, ledger.identity_runtime, limiter, {"JOOBQUI_SIGNUP_POLICY" => "open"}, mailer: mailer)
      login = PL::CP::PasswordLogin.new(db, limiter, directory, PL::CP::PostgresBrowserSessions.new(db), nil, recovery)
      unverified = "unverified-#{UUID.random}@example.test"
      login.signup(unverified, "unverifieduser", "StrongSecretPassw0rd!", "Unverified Company", nil, "127.0.0.1", accept_terms: true)
      db.query_one("SELECT email_verified FROM accounts WHERE email=$1", unverified, as: Bool).should be_false

      recovery.request_link(unverified, "reset")
      mailer.sent.size.should eq(2) # the sign-up's verify link, then the reset link
      to, subject, html = mailer.sent.last
      to.should eq(unverified)
      subject.should eq("Reset your JoobQ password")
      html.should contain("/ui/?recovery=reset#token=")

      recovery.reset(PL.token_in(html), "a-new-long-password")
      db.query_one("SELECT email_verified FROM accounts WHERE email=$1", unverified, as: Bool).should be_true
      cookie, body = login.call(unverified, "a-new-long-password", nil, "127.0.0.1")
      JSON.parse(body)["organization_id"].as_s.should_not be_empty
      expect_raises(PL::CP::ApiFailure, "invalid_recovery_token") { recovery.reset(PL.token_in(html), "another-long-password") }
    end

    it "keeps a hand-granted licence usable after its verification is more than 90 seconds old" do
      granted = state.organizations.create("granted-#{UUID.random}", "Granted organization")
      state.organizations.grant(granted.id, account, PL::T::Role::Admin)
      ledger.platform_override_license(granted.id, PL::CP::PlatformLicenseOverrideRequest.new(tier: "enterprise", state: "active", max_users: 0, max_deployments: 3, sso_allowed: true, paid_until: Time.utc + 30.days))
      target, _, _ = ledger.register(actor.copy_with(organization_id: granted.id), "https://granted-#{UUID.random.to_s[0..7]}.example")
      db.exec("UPDATE billing_accounts SET verified_at=now()-interval '1 hour' WHERE organization_id=$1", granted.id)
      # Without Stripe (no billing refresh), the runtime reads the row itself: the bootstrap/Enterprise case.
      runtime = ledger.identity_runtime
      saved = runtime.billing_refresh
      begin
        runtime.billing_refresh = nil
        JSON.parse(runtime.introspect_token(target.id.to_s, "not-a-token"))["reason"].as_s.should eq("session_revoked")
      ensure
        runtime.billing_refresh = saved
      end
    end

    it "upserts a platform override, clears it, and attaches a real Stripe customer in place of the placeholder" do
      fresh = state.organizations.create("override-#{UUID.random}", "Never billed")
      ledger.platform_override_license(fresh.id, PL::CP::PlatformLicenseOverrideRequest.new(tier: "enterprise", state: "active", max_users: 0, max_deployments: 3, sso_allowed: true, paid_until: Time.utc + 30.days))
      db.query_one("SELECT tier, manual_override, customer_id FROM billing_accounts WHERE organization_id=$1", fresh.id, as: {String, Bool, String}).should eq({"enterprise", true, "manual:#{fresh.id}"})
      ledger.customer(fresh.id).should be_nil
      ledger.eligible?(fresh.id).should be_true

      ledger.platform_clear_override(fresh.id).should be_true
      ledger.platform_clear_override(fresh.id).should be_false
      ledger.eligible?(fresh.id).should be_false
      db.query_one("SELECT manual_override, state FROM billing_accounts WHERE organization_id=$1", fresh.id, as: {Bool, String}).should eq({false, "unverified"})

      customer = "cus_#{UUID.random.to_s.delete('-')}"
      ledger.platform_attach_customer(fresh.id, customer)
      ledger.customer(fresh.id).should eq(customer)
      expect_raises(PL::L::Failure, "customer_already_attached") { ledger.platform_attach_customer(fresh.id, "cus_another123") }
      expect_raises(PL::L::Failure, "customer_already_attached") { ledger.platform_attach_customer(org.id, customer) }
      expect_raises(PL::L::Failure, "invalid_billing_reference") { ledger.platform_attach_customer(fresh.id, "manual:x") }
      ledger.attach_customer(fresh.id, "cus_ignored123").should eq(customer)
      db.query_one("SELECT count(*) FROM control_audit WHERE organization_id=$1 AND action IN ('platform.license.clear_override','billing.customer.attach')", fresh.id, as: Int64).should eq(3)

      cli_out = IO::Memory.new
      PL::CP::CLI.run(["platform:clear-override", fresh.id.to_s], stdout: cli_out).should eq(0)
      cli_out.to_s.should contain("No manual licence")
    end

    it "never lets one customer pay for two subscriptions" do
      single = state.organizations.create("single-#{UUID.random}", "Single")
      state.organizations.grant(single.id, account, PL::T::Role::Admin)
      shop = PL::Gateway.new
      shop.customer_id = "cus_#{UUID.random.to_s.delete('-')}"
      shop.eligible = false
      sales = PL::L::Billing.new(ledger, shop)
      buyer = actor.copy_with(organization_id: single.id)

      # A subscription that is not cancelled (unpaid beyond the grace, refunded): settled in Stripe's portal, not replaced.
      shop.open_subscription = true
      expect_raises(PL::L::Failure, "subscription_exists") { sales.checkout(buyer, "key-second", "pro", "monthly") }
      shop.created.should be_empty
      shop.open_subscription = false

      # Monthly is open in another tab and the customer now picks yearly: the monthly session is expired first.
      shop.open = [PL::L::OpenCheckout.new("cs_test_monthly1", "pro_monthly", "https://checkout.stripe.com/c/pay/monthly")]
      sales.checkout(buyer, "key-yearly", "pro", "yearly").should eq("https://checkout.stripe.com/c/pay/test")
      shop.expired.should eq(["cs_test_monthly1"])
      shop.created.should eq(["initial:key-yearly"]) # the caller's key: a later request is a new session, a retry is not

      # The same plan again (a second click): the open session is handed back, nothing new is made.
      shop.open = [PL::L::OpenCheckout.new("cs_test_yearly1", "pro_yearly", "https://checkout.stripe.com/c/pay/yearly"),
                   PL::L::OpenCheckout.new("cs_test_old1", nil, "https://checkout.stripe.com/c/pay/old")]
      sales.checkout(buyer, "key-yearly-again", "pro", "yearly").should eq("https://checkout.stripe.com/c/pay/yearly")
      shop.created.size.should eq(1)
      shop.expired.should eq(["cs_test_monthly1", "cs_test_old1"])
    end

    it "sells only the plans with a price through Checkout, by tier and billing interval" do
      tiered = state.organizations.create("tiered-#{UUID.random}", "Tiered")
      state.organizations.grant(tiered.id, account, PL::T::Role::Admin)
      shop = PL::Gateway.new
      shop.customer_id = "cus_#{UUID.random.to_s.delete('-')}"
      shop.eligible = false
      sales = PL::L::Billing.new(ledger, shop)
      buyer = actor.copy_with(organization_id: tiered.id)
      expect_raises(PL::L::Failure, "tier_not_self_serve") { sales.checkout(buyer, "key-enterprise", "enterprise", "yearly") }
      expect_raises(PL::L::Failure, "invalid_license_plan") { sales.checkout(buyer, "key-enterprise-m", "enterprise", "monthly") }
      expect_raises(PL::L::Failure, "invalid_license_tier") { sales.checkout(buyer, "key-team", "team", "monthly") }
      expect_raises(PL::L::Failure, "invalid_license_tier") { sales.checkout(buyer, "key-bogus", "bogus", "monthly") }
      expect_raises(PL::L::Failure, "invalid_billing_interval") { sales.checkout(buyer, "key-weekly", "pro", "weekly") }
      sales.plans.should eq(%w[pro_monthly pro_yearly])
      sales.tiers.should eq(%w[pro])
      sales.checkout(buyer, "key-pro-y", "pro", "yearly").should start_with("https://checkout.stripe.com/")
      sales.checkout(buyer, "key-pro-default").should start_with("https://checkout.stripe.com/")
      shop.last_plan.try(&.key).should eq("pro_monthly") # no interval: Pro is sold monthly
      # Enterprise is sold yearly only, so that is its default; without a price it is refused like the yearly plan.
      expect_raises(PL::L::Failure, "tier_not_self_serve") { sales.checkout(buyer, "key-enterprise-default", "enterprise") }
      shop.sold = shop.sold + [PL::L::Plan.parse("enterprise_yearly")]
      sales.checkout(buyer, "key-enterprise-default-2", "enterprise").should start_with("https://checkout.stripe.com/")
      shop.last_plan.try(&.key).should eq("enterprise_yearly")
    end

    it "adds the extra deployments an organization was granted to its tier's, and keeps them when the subscription is re-read" do
      grown = state.organizations.create("grown-#{UUID.random}", "Grown")
      customer = "cus_#{UUID.random.to_s.delete('-')}"
      sub = "sub_#{UUID.random.to_s.delete('-')}"
      ledger.attach_customer(grown.id, customer)
      evidence = PL::L::Subscription.new(customer, sub, "active", Time.utc + 30.days, true, "pro")
      limit = -> { db.query_one("SELECT max_deployments FROM billing_accounts WHERE organization_id=$1", grown.id, as: Int32) }

      ledger.update(evidence)
      limit.call.should eq(1)
      db.exec("UPDATE billing_accounts SET extra_deployments=2 WHERE organization_id=$1", grown.id)
      ledger.update(evidence)
      limit.call.should eq(3)
      expect_raises(CQL::Postgres::CheckViolation) { db.exec("UPDATE billing_accounts SET extra_deployments=-1 WHERE organization_id=$1", grown.id) }
      expect_raises(CQL::Postgres::CheckViolation) { db.exec("UPDATE billing_accounts SET extra_deployments=101 WHERE organization_id=$1", grown.id) }

      # Extras ride only on Pro: a move to Enterprise clears them (exactly its 100, audited 2->0), and a manual licence keeps its own number.
      ledger.update(PL::L::Subscription.new(customer, sub, "active", Time.utc + 30.days, true, "enterprise"))
      limit.call.should eq(100)
      db.query_one("SELECT extra_deployments FROM billing_accounts WHERE organization_id=$1", grown.id, as: Int32).should eq(0)
      db.query_all("SELECT outcome FROM control_audit WHERE organization_id=$1 AND action='platform.extra_deployments'", grown.id, as: String).should eq(["2->0"])
      db.exec("UPDATE billing_accounts SET manual_override=true, max_deployments=40 WHERE organization_id=$1", grown.id)
      ledger.update(evidence)
      limit.call.should eq(40)
    end

    it "lets an operator grant extra deployments, audited, so a Pro organization registers a second server" do
      grown = state.organizations.create("extra-#{UUID.random}", "Extra")
      state.organizations.grant(grown.id, account, PL::T::Role::Admin)
      customer = "cus_#{UUID.random.to_s.delete('-')}"
      ledger.attach_customer(grown.id, customer)
      ledger.update(PL::L::Subscription.new(customer, "sub_#{UUID.random.to_s.delete('-')}", "active", Time.utc + 30.days, true, "pro"))
      buyer = actor.copy_with(organization_id: grown.id)
      ledger.register(buyer, "https://one.example")
      expect_raises(PL::L::Failure, "deployment_limit_reached") { ledger.register(buyer, "https://two.example") }

      ledger.platform_set_extra_deployments(grown.id, 1, "cli:platform")
      ledger.update(PL::L::Subscription.new(customer, db.query_one("SELECT subscription_id FROM billing_accounts WHERE organization_id=$1", grown.id, as: String), "active", Time.utc + 30.days, true, "pro"))
      ledger.register(buyer, "https://two.example")
      expect_raises(PL::L::Failure, "deployment_limit_reached") { ledger.register(buyer, "https://three.example") }
      db.query_one("SELECT outcome FROM control_audit WHERE organization_id=$1 AND action='platform.extra_deployments' ORDER BY id DESC LIMIT 1", grown.id, as: String).should eq("0->1")

      ledger.platform_set_extra_deployments(grown.id, 0, "cli:platform")
      db.query_one("SELECT max_deployments FROM billing_accounts WHERE organization_id=$1", grown.id, as: Int32).should eq(1)
    end

    it "refuses extra deployments for an unknown organization, a manual licence, or an out-of-range number" do
      expect_raises(PL::L::Failure, "organization_not_found") { ledger.platform_set_extra_deployments(UUID.random, 1) }
      unbilled = state.organizations.create("unbilled-#{UUID.random}", "Unbilled")
      expect_raises(PL::L::Failure, "billing_account_not_found") { ledger.platform_set_extra_deployments(unbilled.id, 1) }
      team = state.organizations.create("enterprise-#{UUID.random}", "Enterprise")
      team_customer = "cus_#{UUID.random.to_s.delete('-')}"
      ledger.attach_customer(team.id, team_customer)
      ledger.update(PL::L::Subscription.new(team_customer, "sub_#{UUID.random.to_s.delete('-')}", "active", Time.utc + 30.days, true, "enterprise"))
      expect_raises(PL::L::Failure, "extra_deployments_pro_only") { ledger.platform_set_extra_deployments(team.id, 1) }
      ledger.platform_set_extra_deployments(team.id, 0)[:max_deployments].should eq(100)
      manual = state.organizations.create("manual-#{UUID.random}", "Manual")
      ledger.platform_override_license(manual.id, PL::CP::PlatformLicenseOverrideRequest.new(tier: "pro", state: "active", max_users: 0, max_deployments: 7, sso_allowed: false, paid_until: Time.utc + 30.days))
      expect_raises(PL::L::Failure, "manual_override_active") { ledger.platform_set_extra_deployments(manual.id, 1) }
      expect_raises(PL::L::Failure, "invalid_extra_deployments") { ledger.platform_set_extra_deployments(manual.id, 101) }
      expect_raises(PL::L::Failure, "invalid_extra_deployments") { ledger.platform_set_extra_deployments(manual.id, -1) }
    end

    it "sets extra deployments from the command line and says what changed" do
      cli_org = state.organizations.create("cli-extra-#{UUID.random}", "CliExtra")
      customer = "cus_#{UUID.random.to_s.delete('-')}"
      ledger.attach_customer(cli_org.id, customer)
      ledger.update(PL::L::Subscription.new(customer, "sub_#{UUID.random.to_s.delete('-')}", "active", Time.utc + 30.days, true, "pro"))
      output = IO::Memory.new
      PL::CP::CLI.run(["platform:extra-deployments", cli_org.id.to_s, "2"], stdout: output).should eq(0)
      JSON.parse(output.to_s).as_h.transform_values(&.raw).should eq({"organization_id" => cli_org.id.to_s, "extra_deployments" => 2_i64, "max_deployments" => 3_i64})
      PL::CP::CLI.run(["platform:extra-deployments", cli_org.id.to_s, "many"], stdout: IO::Memory.new, err: IO::Memory.new).should eq(1)
      refused = IO::Memory.new
      PL::CP::CLI.run(["platform:extra-deployments", cli_org.id.to_s, "101"], stdout: IO::Memory.new, err: refused).should eq(1)
      refused.to_s.should contain("invalid_extra_deployments")
    end

    it "does not let the operator CLI add an account whose address was never verified" do
      cli_org = state.organizations.create("cli-verify-#{UUID.random}", "CLI verify")
      email = "cli-unverified-#{UUID.random}@example.test"
      db.exec("INSERT INTO accounts(email,username,password_hash,active,email_verified) VALUES($1,'pending','unused',true,false)", email)
      err = IO::Memory.new
      PL::CP::CLI.run(["member-add", cli_org.id.to_s, email, "pending", "viewer"], stdout: IO::Memory.new, err: err).should eq(1)
      err.to_s.should contain("not verified")
      db.query_one("SELECT count(*) FROM organization_memberships WHERE organization_id=$1", cli_org.id, as: Int64).should eq(0)
    end

    it "sells extra deployments on Pro without a product cap, and none on Enterprise" do
      PL::L::Tier::Pro.sells_extra_deployments?.should be_true
      PL::L::Tier::Pro.max_extra_deployments.should be_nil
      PL::L::Tier::Enterprise.sells_extra_deployments?.should be_false
    end

    it "grants a Pro organization as many extra deployments as asked, up to the technical ceiling of 100" do
      uncapped = state.organizations.create("uncapped-#{UUID.random}", "Uncapped")
      customer = "cus_#{UUID.random.to_s.delete('-')}"
      ledger.attach_customer(uncapped.id, customer)
      ledger.update(PL::L::Subscription.new(customer, "sub_#{UUID.random.to_s.delete('-')}", "active", Time.utc + 30.days, true, "pro"))
      audits = -> { db.query_one("SELECT count(*) FROM control_audit WHERE organization_id=$1 AND action='platform.extra_deployments'", uncapped.id, as: Int64) }
      stored = -> { db.query_one("SELECT extra_deployments, max_deployments FROM billing_accounts WHERE organization_id=$1", uncapped.id, as: {Int32, Int32}) }

      ledger.platform_set_extra_deployments(uncapped.id, 3)[:max_deployments].should eq(4)
      ledger.platform_set_extra_deployments(uncapped.id, 4)[:max_deployments].should eq(5)
      ledger.platform_set_extra_deployments(uncapped.id, 10)[:max_deployments].should eq(11)
      ledger.platform_set_extra_deployments(uncapped.id, 100)[:max_deployments].should eq(101)
      stored.call.should eq({100, 101})
      audits.call.should eq(4)

      refusal = expect_raises(PL::L::Failure, "invalid_extra_deployments") { ledger.platform_set_extra_deployments(uncapped.id, 101) }
      refusal.http_status.should eq(422)
      stored.call.should eq({100, 101})
      audits.call.should eq(4)
    end

    it "keeps the extras of a Pro organization across a renewal, and refuses them on Enterprise" do
      renewed = state.organizations.create("renewal-#{UUID.random}", "Renewal")
      customer = "cus_#{UUID.random.to_s.delete('-')}"
      ledger.attach_customer(renewed.id, customer)
      evidence = PL::L::Subscription.new(customer, "sub_#{UUID.random.to_s.delete('-')}", "active", Time.utc + 30.days, true, "pro")
      ledger.update(evidence)
      ledger.platform_set_extra_deployments(renewed.id, 6)
      ledger.update(evidence)
      db.query_one("SELECT extra_deployments, max_deployments FROM billing_accounts WHERE organization_id=$1", renewed.id, as: {Int32, Int32}).should eq({6, 7})

      ent = state.organizations.create("ent-extras-#{UUID.random}", "EntExtras")
      ent_customer = "cus_#{UUID.random.to_s.delete('-')}"
      ledger.attach_customer(ent.id, ent_customer)
      ledger.update(PL::L::Subscription.new(ent_customer, "sub_#{UUID.random.to_s.delete('-')}", "active", Time.utc + 30.days, true, "enterprise"))
      expect_raises(PL::L::Failure, "extra_deployments_pro_only") { ledger.platform_set_extra_deployments(ent.id, 1) }
    end

    it "takes more than three extras from the command line, and refuses above the ceiling with the refusal's code" do
      cli_org = state.organizations.create("cli-extras-#{UUID.random}", "CliExtras")
      customer = "cus_#{UUID.random.to_s.delete('-')}"
      ledger.attach_customer(cli_org.id, customer)
      ledger.update(PL::L::Subscription.new(customer, "sub_#{UUID.random.to_s.delete('-')}", "active", Time.utc + 30.days, true, "pro"))
      PL::CP::CLI.run(["platform:extra-deployments", cli_org.id.to_s, "5"], stdout: IO::Memory.new).should eq(0)
      db.query_one("SELECT extra_deployments FROM billing_accounts WHERE organization_id=$1", cli_org.id, as: Int32).should eq(5)
      refused = IO::Memory.new
      PL::CP::CLI.run(["platform:extra-deployments", cli_org.id.to_s, "101"], stdout: IO::Memory.new, err: refused).should eq(1)
      refused.to_s.should contain("invalid_extra_deployments")
      db.query_one("SELECT extra_deployments FROM billing_accounts WHERE organization_id=$1", cli_org.id, as: Int32).should eq(5)
    end

    it "states the technical ceiling, not a product cap, in the command's usage message" do
      usage = IO::Memory.new
      PL::CP::CLI.run(["platform:extra-deployments"], stdout: IO::Memory.new, err: usage).should eq(1)
      usage.to_s.should contain("0..100 for Pro")
      usage.to_s.should_not contain("more is Enterprise")
    end

    it "flags no add-on quantity on a Pro subscription: there is no cap to be over, and the licence is unchanged" do
      flags = ->(id : UUID) { db.query_one("SELECT count(*) FROM control_audit WHERE organization_id=$1 AND action='billing.extra_deployments_over_cap'", id, as: Int64) }
      [0, 3, 4, 50].each do |quantity|
        created = state.organizations.create("addon-#{quantity}-#{UUID.random}", "Addon")
        customer = "cus_#{UUID.random.to_s.delete('-')}"
        ledger.attach_customer(created.id, customer)
        ledger.update(PL::L::Subscription.new(customer, "sub_#{UUID.random.to_s.delete('-')}", "active", Time.utc + 30.days, true, "pro", add_on_quantity: quantity))
        flags.call(created.id).should eq(0)
        db.query_one("SELECT state, tier, extra_deployments, max_deployments FROM billing_accounts WHERE organization_id=$1", created.id, as: {String, String, Int32, Int32}).should eq({"active", "pro", 0, 1})
      end
    end

    it "moves Starter and Team organizations to Pro: Team keeps its three deployments as extras, manual licences keep their numbers" do
      org_with = ->(tier : String, max_users : Int32, max_deployments : Int32, sso : Bool, manual : Bool, extra : Int32) do
        created = state.organizations.create("legacy-#{UUID.random}", "Legacy")
        db.exec("INSERT INTO billing_accounts(organization_id, customer_id, state, tier, max_users, max_deployments, extra_deployments, sso_allowed, manual_override) VALUES ($1, $2, 'active', $3, $4, $5, $6, $7, $8)",
          created.id, "cus_#{UUID.random.to_s.delete('-')}", tier, max_users, max_deployments, extra, sso, manual)
        created.id
      end
      row = ->(id : UUID) { db.query_one("SELECT tier, max_users, max_deployments, extra_deployments, sso_allowed, max_instances FROM billing_accounts WHERE organization_id=$1", id, as: {String, Int32, Int32, Int32, Bool, Int32?}) }
      starter = org_with.call("starter", 5, 1, false, false, 0)
      team = org_with.call("team", 25, 3, true, false, 0)
      spaced = org_with.call(" Team ", 25, 3, true, false, 0)
      team_with_extras = org_with.call("team", 25, 7, true, false, 4)
      manual_team = org_with.call("team", 25, 9, true, true, 0)
      manual_mixed = org_with.call("Starter", 5, 2, false, true, 0)
      enterprise = org_with.call("enterprise", 0, 10, true, false, 0)

      2.times { PL::CP::Migrations::RetireStarterAndTeam::STATEMENTS.each { |statement| db.exec(statement) } } # twice: it is idempotent

      row.call(starter).should eq({"pro", 0, 1, 0, false, nil})
      row.call(team).should eq({"pro", 0, 3, 2, false, 5})
      row.call(spaced).should eq({"pro", 0, 3, 2, false, 5})
      row.call(team_with_extras).should eq({"pro", 0, 7, 6, false, 5})
      row.call(manual_team).should eq({"pro", 25, 9, 0, true, 5})
      row.call(manual_mixed).should eq({"pro", 5, 2, 0, false, nil})
      row.call(enterprise).should eq({"enterprise", 0, 10, 0, true, nil})
      db.query_one("SELECT column_default FROM information_schema.columns WHERE table_name='billing_accounts' AND column_name='tier'", as: String).should contain("pro")
    end

    it "keeps a renewing subscription licensed between the period's end and Stripe's charge" do
      renewing = state.organizations.create("renew-#{UUID.random}", "Renew")
      customer = "cus_#{UUID.random.to_s.delete('-')}"
      sub = "sub_#{UUID.random.to_s.delete('-')}"
      ledger.attach_customer(renewing.id, customer)
      period_end = Time.utc + 10.minutes
      ledger.update(PL::L::Subscription.new(customer, sub, "active", period_end, true, "enterprise"))
      # A paid period runs the margin longer, so the period's last second locks nobody out.
      stored = db.query_one("SELECT paid_until FROM billing_accounts WHERE organization_id=$1", renewing.id, as: Time)
      (stored - (period_end + PL::L::Ledger::RENEWAL_MARGIN)).abs.should be < 1.second

      # The period rolled over an hour ago: the invoice is a draft, nothing is paid, nothing failed.
      rolled = Time.utc - 1.hour
      ledger.update(PL::L::Subscription.new(customer, sub, "active", rolled + 30.days, false, "enterprise", nil, rolled))
      db.query_one("SELECT state FROM billing_accounts WHERE organization_id=$1", renewing.id, as: String).should eq("active")
      margin_end = db.query_one("SELECT paid_until FROM billing_accounts WHERE organization_id=$1", renewing.id, as: Time)
      (margin_end - (rolled + PL::L::Ledger::RENEWAL_MARGIN)).abs.should be < 1.second
      # A second event in the same wait does not extend it, and a failed charge afterwards still gets the grace.
      ledger.update(PL::L::Subscription.new(customer, sub, "active", rolled + 30.days, false, "enterprise", nil, rolled))
      (db.query_one("SELECT paid_until FROM billing_accounts WHERE organization_id=$1", renewing.id, as: Time) - margin_end).abs.should be < 1.second
      ledger.update(PL::L::Subscription.new(customer, sub, "past_due", rolled + 30.days, false, "enterprise", rolled))
      db.query_one("SELECT state FROM billing_accounts WHERE organization_id=$1", renewing.id, as: String).should eq("active")

      # Still unpaid once the margin is over: the licence ends.
      old = Time.utc - 2.days
      ledger.update(PL::L::Subscription.new(customer, sub, "active", old + 30.days, false, "enterprise", nil, old))
      db.query_one("SELECT state FROM billing_accounts WHERE organization_id=$1", renewing.id, as: String).should eq("unverified")
      # A subscription that was not active gets no margin from a draft invoice.
      ledger.update(PL::L::Subscription.new(customer, sub, "active", rolled + 30.days, false, "enterprise", nil, rolled))
      db.query_one("SELECT state FROM billing_accounts WHERE organization_id=$1", renewing.id, as: String).should eq("unverified")
    end

    it "keeps a past-due renewal active for the grace period counted from the unpaid period, then ends it" do
      graced = state.organizations.create("grace-#{UUID.random}", "Grace")
      customer = "cus_#{UUID.random.to_s.delete('-')}"
      sub = "sub_#{UUID.random.to_s.delete('-')}"
      ledger.attach_customer(graced.id, customer)
      ledger.update(PL::L::Subscription.new(customer, sub, "active", Time.utc + 1.day, true, "enterprise"))
      ledger.eligible?(graced.id).should be_true

      started = Time.utc - 2.days
      ledger.update(PL::L::Subscription.new(customer, sub, "past_due", Time.utc + 28.days, false, "enterprise", started))
      ledger.eligible?(graced.id).should be_true
      paid_until = db.query_one("SELECT paid_until FROM billing_accounts WHERE organization_id=$1", graced.id, as: Time)
      (paid_until - (started + 7.days)).abs.should be < 1.second
      # A later event in the same arrears does not extend it.
      ledger.update(PL::L::Subscription.new(customer, sub, "past_due", Time.utc + 28.days, false, "enterprise", started))
      (db.query_one("SELECT paid_until FROM billing_accounts WHERE organization_id=$1", graced.id, as: Time) - paid_until).abs.should be < 1.second

      ledger.update(PL::L::Subscription.new(customer, sub, "past_due", Time.utc + 28.days, false, "enterprise", Time.utc - 8.days))
      ledger.eligible?(graced.id).should be_false
      # A refund or dispute has no grace (no arrears date), even on an active row.
      ledger.update(PL::L::Subscription.new(customer, sub, "active", Time.utc + 1.day, true, "enterprise"))
      ledger.update(PL::L::Subscription.new(customer, sub, "active", Time.utc + 1.day, false, "enterprise"))
      ledger.eligible?(graced.id).should be_false

      no_grace = PL::L::Ledger.new(db, grace_days: 0)
      ledger.update(PL::L::Subscription.new(customer, sub, "active", Time.utc + 1.day, true, "enterprise"))
      no_grace.update(PL::L::Subscription.new(customer, sub, "past_due", Time.utc + 28.days, false, "enterprise", Time.utc - 1.hour))
      ledger.eligible?(graced.id).should be_false
    end

    it "reconciles subscriptions whose evidence is older than six hours and downgrades them" do
      stale_org = state.organizations.create("stale-#{UUID.random}", "Stale")
      stale = PL::Gateway.new
      stale.customer_id = "cus_#{UUID.random.to_s.delete('-')}"
      stale.subscription_id = "sub_#{UUID.random.to_s.delete('-')}"
      ledger.attach_customer(stale_org.id, stale.customer_id)
      ledger.update(stale.subscription(stale.subscription_id))
      db.exec("UPDATE billing_accounts SET verified_at=now()-interval '7 hours' WHERE organization_id=$1", stale_org.id)
      stale.eligible = false
      before = stale.reads
      PL::L::Billing.new(ledger, stale).reconcile_stale(limit: 200)
      stale.reads.should be > before
      db.query_one("SELECT state FROM billing_accounts WHERE organization_id=$1", stale_org.id, as: String).should eq("unverified")
      ledger.stale_subscriptions(limit: 200).includes?(stale_org.id).should be_false
    end

    it "invalidates licensed credentials when an organization membership is removed" do
      target = ledger.deployments(org.id).first
      verifier = Random::Secure.urlsafe_base64(48)
      challenge = Base64.urlsafe_encode(Digest::SHA256.digest(verifier), padding: false)
      callback = ledger.authorize_oidc(actor, target.id, browser, challenge, Random::Secure.urlsafe_base64(32), target.callback, "selfhost:operate", "")
      access = JSON.parse(ledger.identity_runtime.exchange_deployment_code(target.id.to_s, "", URI.parse(callback).query_params["code"], verifier, target.callback))["access_token"].as_s
      JSON.parse(ledger.identity_runtime.introspect_token(target.id.to_s, access))["active"].as_bool.should be_true
      db.exec("DELETE FROM organization_memberships WHERE organization_id=$1 AND account_id=$2", org.id, account)
      JSON.parse(ledger.identity_runtime.introspect_token(target.id.to_s, access))["active"].as_bool.should be_false
      db.query_one("SELECT count(*) FROM licensed_access_tokens WHERE organization_id=$1 AND account_id=$2", org.id, account, as: Int64).should eq(0)
      state.organizations.grant(org.id, account, PL::T::Role::Admin)
    end

    it "authenticates SaaS passwords without creating browser-visible source tokens" do
      login = PL::CP::PasswordLogin.new(db, limiter, directory, PL::CP::PostgresBrowserSessions.new(db))
      email = db.query_one("SELECT email FROM accounts WHERE id=$1", account, as: String)
      cookie, body = login.call(email, password, org.id.to_s, "127.0.0.1")
      JSON.parse(body)["account_id"].as_i64.should eq(account)
      auth = PL::CP::PostgresAuthenticator.new(db)
      auth.authenticate(cookie, org.id.to_s).not_nil!.account_id.should eq(account)
      expect_raises(PL::CP::ApiFailure, "invalid_credentials") { login.call(email, "wrong", org.id.to_s, "127.0.0.1") }
      db.exec("UPDATE accounts SET mfa_enabled=true WHERE id=$1", account)
      expect_raises(PL::CP::ApiFailure, "invalid_credentials") { login.call(email, password, org.id.to_s, "127.0.0.1") }
      db.exec("UPDATE accounts SET mfa_enabled=false WHERE id=$1", account)
      limiter.enabled = false
      expect_raises(PL::CP::ApiFailure, "rate_limited") { login.call(email, password, org.id.to_s, "127.0.0.1") }
      limiter.enabled = true
    end

    it "does not let one address lock the owner of an account out of signing in from another" do
      real = PL::CP::PostgresRateLimits.new(db)
      login = PL::CP::PasswordLogin.new(db, real, directory, PL::CP::PostgresBrowserSessions.new(db))
      email = db.query_one("SELECT email FROM accounts WHERE id=$1", account, as: String)
      stranger = "198.51.100.#{Random.rand(1..250)}-#{UUID.random}"
      5.times { expect_raises(PL::CP::ApiFailure, "invalid_credentials") { login.call(email, "wrong-guess", org.id.to_s, stranger) } }
      expect_raises(PL::CP::ApiFailure, "rate_limited") { login.call(email, "wrong-guess", org.id.to_s, stranger) }
      expect_raises(PL::CP::ApiFailure, "rate_limited") { login.call(email, password, org.id.to_s, stranger) }

      _, body = login.call(email, password, org.id.to_s, "203.0.113.#{Random.rand(1..250)}-#{UUID.random}")
      JSON.parse(body)["account_id"].as_i64.should eq(account)
    end

    it "counts an IPv6 caller by its /64 network, so a fresh address from the same network does not reset the limit" do
      PL::CP::PasswordLogin.network("203.0.113.9").should eq("203.0.113.9")
      PL::CP::PasswordLogin.network("2001:db8:1:2:aaaa:bbbb:cccc:dddd").should eq(PL::CP::PasswordLogin.network("2001:db8:1:2::7"))
      PL::CP::PasswordLogin.network("2001:db8:1:2::7").should_not eq(PL::CP::PasswordLogin.network("2001:db8:1:3::7"))
      PL::CP::PasswordLogin.network("not-an-address").should eq("not-an-address")

      real = PL::CP::PostgresRateLimits.new(db)
      login = PL::CP::PasswordLogin.new(db, real, directory, PL::CP::PostgresBrowserSessions.new(db))
      email = db.query_one("SELECT email FROM accounts WHERE id=$1", account, as: String)
      net = "2001:db8:#{Random.rand(1..60000).to_s(16)}:#{Random.rand(1..60000).to_s(16)}"
      5.times { |i| expect_raises(PL::CP::ApiFailure, "invalid_credentials") { login.call(email, "wrong-guess", org.id.to_s, "#{net}::#{i + 1}") } }
      expect_raises(PL::CP::ApiFailure, "rate_limited") { login.call(email, "wrong-guess", org.id.to_s, "#{net}:9::9") }
    end

    it "still hands the administrator the Stripe address when the audit row cannot be written" do
      sold = state.organizations.create("lost-audit-#{UUID.random}", "Lost audit")
      state.organizations.grant(sold.id, account, PL::T::Role::Admin)
      shop = PL::Gateway.new
      shop.customer_id = "cus_#{UUID.random.to_s.delete('-')}"
      shop.eligible = false
      sales = PL::L::Billing.new(PL::LostAuditLedger.new(db), shop)
      sales.checkout(actor.copy_with(organization_id: sold.id), "key-lost", "pro", "monthly").should start_with("https://")
    end

    it "connects a self-hosted server by device code: licence once, reconnect rotates, self-disable" do
      ledger.attach_customer(org.id, gateway.customer_id)
      ledger.update(gateway.subscription(gateway.subscription_id))
      # The organization's one deployment slot is taken by the earlier example: free it for this one, give it back after.
      parked = db.query_all("UPDATE licensed_deployments SET disabled_at=now() WHERE organization_id=$1 AND disabled_at IS NULL RETURNING id", org.id, as: UUID)
      origin = "https://connect-#{Random::Secure.hex(4)}.example"

      expect_raises(PL::L::Failure, "https_origin_required") { ledger.device_authorize("http://plain.example", "", "1", nil, "127.0.0.1") }
      grant = ledger.device_authorize(origin, "Prod", "1.2.3", nil, "127.0.0.1")
      grant.user_code.should match(/\A[A-Z2]{4}-[A-Z2]{4}\z/)
      grant.interval.should eq(5)
      expect_raises(PL::L::Failure, "admin_required") { ledger.device_decide(viewer, grant.user_code, true) }
      expect_raises(PL::L::Failure, "authorization_pending") { ledger.device_token(grant.device_code) }
      db.query_one("SELECT count(*) FROM licensed_device_requests WHERE device_hash=$1 OR user_code_hash=$1", grant.device_code, as: Int64).should eq(0)
      request = ledger.device_lookup(actor, grant.user_code.downcase.delete('-'))
      request.origin.should eq(origin)
      request.name.should eq("Prod")
      request.software_version.should eq("1.2.3")
      request.client_ip.should eq("127.0.0.1")
      request.reconnect.should be_false
      ledger.device_decide(actor, grant.user_code, true)
      db.exec("UPDATE licensed_device_requests SET last_polled_at=NULL")
      connection, organization = ledger.device_token(grant.device_code)
      organization.should eq("Licensed organization")
      key = connection.license_key
      key.should start_with("jq_lic_")
      db.exec("UPDATE licensed_device_requests SET last_polled_at=NULL")
      expect_raises(PL::L::Failure, "invalid_grant") { ledger.device_token(grant.device_code) }
      first = PL::L::SmartToken.parse?(key, nil, verify: false).not_nil!
      first.claims.origin.should eq(origin)
      ledger.heartbeat(first.claims.deployment_id, first.secret, origin, 1, "1").status.should eq("active")

      # Connecting again from the same address reconnects the same deployment with new credentials.
      again_grant = ledger.device_authorize(origin, "Prod", "1", nil, "127.0.0.1")
      ledger.device_lookup(actor, again_grant.user_code).reconnect.should be_true
      ledger.device_decide(actor, again_grant.user_code, true)
      again = PL::L::SmartToken.parse?(ledger.device_token(again_grant.device_code)[0].license_key, nil, verify: false).not_nil!
      again.claims.deployment_id.should eq(first.claims.deployment_id)
      expect_raises(PL::L::Failure, "unauthorized") { ledger.heartbeat(first.claims.deployment_id, first.secret, origin, 1, "1") }

      # An expired code is refused.
      stale = ledger.device_authorize(origin, "Prod", "1", nil, "127.0.0.1")
      db.exec("UPDATE licensed_device_requests SET expires_at = now() - interval '1 second' WHERE status='pending'")
      expect_raises(PL::L::Failure, "invalid_user_code") { ledger.device_decide(actor, stale.user_code, true) }
      expect_raises(PL::L::Failure, "expired_token") { ledger.device_token(stale.device_code) }

      current = again
      expect_raises(PL::L::Failure, "unauthorized") { ledger.self_disable(current.claims.deployment_id, "0" * 64) }
      ledger.self_disable(current.claims.deployment_id, current.secret)
      expect_raises(PL::L::Failure, "deployment_disabled") { ledger.heartbeat(current.claims.deployment_id, current.secret, origin, 1, "1") }
    ensure
      parked.try &.each { |id| db.exec("UPDATE licensed_deployments SET disabled_at=NULL WHERE id=$1", id) }
    end
  end
end
