require "spec"
require "../../src/cli/control_plane_cli"

describe "The Pro tier" do
  tier = JoobQUI::Licensing::Tier::Pro

  it "has unlimited users, one deployment and no single sign-on" do
    tier.max_users.should eq(0)
    tier.max_deployments.should eq(1)
    tier.sso_allowed?.should be_false
    tier.default_max_instances.should eq(2)
  end

  it "is spelled pro on the wire and parses from it" do
    tier.wire.should eq("pro")
    JoobQUI::Licensing::Tier.parse("Pro").should eq(tier)
    JoobQUI::Licensing::Tier.limits_for("pro").should eq({max_users: 0, max_deployments: 1, sso_allowed: false})
  end
end

alias LicensingTier = JoobQUI::Licensing::Tier

describe "Tier limits" do
  it "keeps every tier's limits as sold: {users, deployments, instances, sso}" do
    {
      LicensingTier::Starter    => {5, 1, 2, false},
      LicensingTier::Team       => {25, 3, 5, true},
      LicensingTier::Enterprise => {0, 10, 0, true},
      LicensingTier::Pro        => {0, 1, 2, false},
    }.each do |tier, limits|
      {tier.max_users, tier.max_deployments, tier.default_max_instances, tier.sso_allowed?}.should eq(limits)
    end
  end

  it "reads the wire name case-insensitively, refuses an unknown one and writes json" do
    LicensingTier.from_wire?(" PRO ").should eq(LicensingTier::Pro)
    expect_raises(JoobQUI::Licensing::Failure, "invalid_license_tier") { LicensingTier.parse("bogus") }
    LicensingTier::Pro.to_json.should eq(%("pro"))
    LicensingTier.from_json(%("pro")).should eq(LicensingTier::Pro)
  end
end

alias LicensingPlan = JoobQUI::Licensing::Plan

describe "The plan catalog" do
  it "gives each plan its tier, billing interval and whether it is an add-on" do
    {
      "pro_monthly"                  => {"pro", "monthly", false},
      "pro_yearly"                   => {"pro", "yearly", false},
      "enterprise_yearly"            => {"enterprise", "yearly", false},
      "pro_extra_deployment_monthly" => {"pro", "monthly", true},
      "pro_extra_deployment_yearly"  => {"pro", "yearly", true},
    }.each do |key, expected|
      plan = LicensingPlan.parse(key)
      {plan.tier.wire, plan.interval.wire, plan.add_on?}.should eq(expected)
      plan.key.should eq(key)
    end
  end

  it "refuses a key that is not a plan, as a client error" do
    LicensingPlan.parse?("starter").should be_nil
    LicensingPlan.parse?("PRO_MONTHLY").should be_nil
    expect_raises(JoobQUI::Licensing::Failure, "invalid_license_plan") { LicensingPlan.parse("team_monthly") }
  end

  it "reads a tier and an interval as the base plan, never as an add-on" do
    LicensingPlan.for(LicensingTier::Pro, JoobQUI::Licensing::Interval::Yearly).key.should eq("pro_yearly")
    LicensingPlan.for(LicensingTier::Pro, JoobQUI::Licensing::Interval::Monthly).add_on?.should be_false
    LicensingPlan.for(LicensingTier::Enterprise, JoobQUI::Licensing::Interval::Yearly).key.should eq("enterprise_yearly")
    LicensingPlan::KEYS.size.should eq(5)
  end

  it "refuses a tier and interval pair that is not sold" do
    expect_raises(JoobQUI::Licensing::Failure, "invalid_license_plan") { LicensingPlan.for(LicensingTier::Enterprise, JoobQUI::Licensing::Interval::Monthly) }
    expect_raises(JoobQUI::Licensing::Failure, "invalid_license_plan") { LicensingPlan.for(LicensingTier::Starter, JoobQUI::Licensing::Interval::Monthly) }
  end

  it "finds the extra-deployment add-on that rides on a base plan" do
    LicensingPlan.parse("pro_monthly").add_on_plan.try(&.key).should eq("pro_extra_deployment_monthly")
    LicensingPlan.parse("pro_yearly").add_on_plan.try(&.key).should eq("pro_extra_deployment_yearly")
    LicensingPlan.parse("enterprise_yearly").add_on_plan.should be_nil
    LicensingPlan.parse("pro_extra_deployment_yearly").add_on_plan.should be_nil
  end

  it "reads an interval from text" do
    JoobQUI::Licensing::Interval.from_wire?(" Yearly ").should eq(JoobQUI::Licensing::Interval::Yearly)
    JoobQUI::Licensing::Interval.from_wire?("weekly").should be_nil
  end
end
