require "spec"
require "json"
require "../../src/cli/control_plane_cli"

# catalog/pricing.json is the one place plans, prices, Stripe lookup keys and limits are written (joobqui#99): the website,
# the console and the docs are generated from it. The licensing code keeps its own tables (plan.cr, contracts.cr), so these
# specs keep the two equal: change a plan or a limit in one place and they fail until the other follows.
alias PricingTier = JoobQUI::Licensing::Tier
alias PricingInterval = JoobQUI::Licensing::Interval
alias PricingPlan = JoobQUI::Licensing::Plan

PRICING_CATALOG = JSON.parse(File.read(File.join(__DIR__, "../../catalog/pricing.json")))

# A price the catalog lists, with the tier it belongs to and whether it is an extra-deployment add-on.
record CatalogPlan, key : String, tier : PricingTier, interval : PricingInterval, add_on : Bool

def catalog_plans : Array(CatalogPlan)
  plans = [] of CatalogPlan
  PRICING_CATALOG["tiers"].as_h.each do |name, spec|
    tier = PricingTier.parse(name)
    spec["prices"].as_h.each do |interval, price|
      plans << CatalogPlan.new(price["lookup_key"].as_s, tier, PricingInterval.from_wire?(interval).not_nil!, false)
    end
    if extra = spec["extra_deployment"]?
      extra["prices"].as_h.each do |interval, price|
        plans << CatalogPlan.new(price["lookup_key"].as_s, tier, PricingInterval.from_wire?(interval).not_nil!, true)
      end
    end
  end
  plans
end

describe "catalog/pricing.json" do
  it "lists exactly the plans the licensing code sells" do
    catalog_plans.map(&.key).sort.should eq(PricingPlan::KEYS.sort)
  end

  it "marks the same tiers self-serve as the licensing code sells through Checkout" do
    PRICING_CATALOG["tiers"].as_h.each do |name, spec|
      PricingTier.parse(name).self_serve?.should eq(spec["self_serve"].as_bool)
    end
  end

  it "names each plan's tier, interval and add-on flag as plan.cr does" do
    catalog_plans.each do |listed|
      plan = PricingPlan.parse(listed.key)
      {plan.tier, plan.interval, plan.add_on?}.should eq({listed.tier, listed.interval, listed.add_on})
    end
  end

  it "gives each tier the limits contracts.cr enforces" do
    PRICING_CATALOG["tiers"].as_h.each do |name, spec|
      tier = PricingTier.parse(name)
      limits = spec["limits"]
      seats = limits["seats"].as_s? == "unlimited" ? 0 : limits["seats"].as_i
      {tier.max_users, tier.max_deployments, tier.sso_allowed?}.should eq({seats, limits["deployments"].as_i, limits["sso"].as_bool})
    end
  end

  it "caps the extra deployments of each tier at what Tier#max_extra_deployments enforces: null is no product cap" do
    PRICING_CATALOG["tiers"].as_h.each do |name, spec|
      tier = PricingTier.parse(name)
      extra = spec["extra_deployment"]?
      tier.sells_extra_deployments?.should eq(!extra.nil?)
      next unless extra
      cap = extra["max"].as_i?
      cap.should eq(tier.max_extra_deployments)
    end
  end

  it "sells an add-on price exactly where plan.cr pairs one with a base plan" do
    plans = catalog_plans
    plans.reject(&.add_on).each do |base|
      in_catalog = plans.any? { |other| other.add_on && other.tier == base.tier && other.interval == base.interval }
      PricingPlan.parse(base.key).add_on_plan.nil?.should eq(!in_catalog)
    end
  end

  it "has every lookup key in the Stripe price list of OPERATIONS.md" do
    operations = File.read(File.join(__DIR__, "../../OPERATIONS.md"))
    catalog_plans.each { |listed| operations.should contain("`#{listed.key}`") }
  end
end
