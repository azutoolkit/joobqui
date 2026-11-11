require "spec"
require "../../src/cli/control_plane_cli"

# The plan matrix and what a licence says it unlocks. `docs/tiers.yml` declares the same numbers; the docs check
# (`docs/scripts/check.mjs`) compares the two, so a change here goes in both.
module EntitlementsSpec
  alias L = JoobQUI::Licensing

  def self.claims(tier : String, features : Array(String)? = nil) : L::EntitlementClaims
    L::EntitlementClaims.new(
      iss: "https://control.example.com",
      org: UUID.random.to_s,
      cid: UUID.random.to_s,
      origin: "https://queues.example",
      tier: tier,
      max_users: 5,
      max_deployments: 1,
      sso_allowed: false,
      iat: Time.utc.to_unix,
      exp: (Time.utc + 30.days).to_unix,
      features: features,
    )
  end
end

describe "The plan matrix" do
  it "gives each plan its limits" do
    matrix = {
      "community"  => {3, 1, false},
      "pro"        => {0, 1, false},
      "enterprise" => {0, 10, true},
      "starter"    => {5, 1, false},
      "team"       => {25, 3, true},
    }
    matrix.each do |name, (users, deployments, sso)|
      limits = JoobQUI::Licensing::Tier.limits_for(name)
      {name, limits[:max_users], limits[:max_deployments], limits[:sso_allowed]}.should eq({name, users, deployments, sso})
    end
  end

  it "keeps audit export for Enterprise and the retired plans, not for Community or Pro" do
    features = {"community" => [] of String, "pro" => [] of String, "enterprise" => ["audit_export"], "starter" => ["audit_export"], "team" => ["audit_export"]}
    features.each do |name, expected|
      JoobQUI::Licensing::Tier.limits_for(name)[:features].should eq(expected)
    end
  end

  it "sells Community, Pro and Enterprise and no longer Starter or Team" do
    sold = JoobQUI::Licensing::Tier.values.select(&.sold?).map(&.wire)
    sold.sort!.should eq(%w[community enterprise pro])
  end

  it "refuses an unknown plan name" do
    expect_raises(JoobQUI::Licensing::Failure) { JoobQUI::Licensing::Tier.limits_for("platinum") }
  end
end

describe "A licence's features" do
  it "carries the features it was minted with" do
    rsa = OpenSSL::PKey::RSA.new(2048)
    secret = Random::Secure.hex(32)
    minted = JoobQUI::Licensing::SmartToken.mint(EntitlementsSpec.claims("pro", ["audit_export"]), secret, rsa.to_pem)
    token = JoobQUI::Licensing::SmartToken.parse(minted, rsa.public_key.to_pem)
    token.claims.feature_list.should eq(["audit_export"])
  end

  it "falls back to the plan's features for a licence minted before features existed" do
    legacy = EntitlementsSpec.claims("team")
    legacy.features.should be_nil
    legacy.feature_list.should eq(["audit_export"])
    EntitlementsSpec.claims("community").feature_list.should be_empty
  end

  it "parses a licence payload with no features key" do
    json = %({"iss":"i","org":"#{UUID.random}","cid":"#{UUID.random}","origin":"https://x.example","tier":"starter","max_users":5,"max_deployments":1,"sso_allowed":false,"iat":1,"exp":2})
    JoobQUI::Licensing::EntitlementClaims.from_json(json).feature_list.should eq(["audit_export"])
  end

  it "answers allows? from the licence, with SSO read from its own claim" do
    team = JoobQUI::Licensing::Entitlement.from_claims(
      JoobQUI::Licensing::EntitlementClaims.new("i", UUID.random.to_s, UUID.random.to_s, "https://x.example", "team", 25, 3, true, Time.utc.to_unix, (Time.utc + 30.days).to_unix),
      "jq_lic_x"
    )
    team.allows?("sso").should be_true
    team.allows?("audit_export").should be_true

    pro = JoobQUI::Licensing::Entitlement.from_claims(EntitlementsSpec.claims("pro"), "jq_lic_x")
    pro.allows?("sso").should be_false
    pro.allows?("audit_export").should be_false
    pro.allows?("nothing_like_it").should be_false
  end

  it "gives the Community entitlement to a licence that lapsed" do
    community = JoobQUI::Licensing::Entitlement.community("lapsed")
    community.eligible.should be_true
    community.status.should eq("lapsed")
    {community.tier, community.max_users, community.max_deployments}.should eq({"community", 3, 1})
    community.allows?("sso").should be_false
    community.allows?("audit_export").should be_false
  end
end
