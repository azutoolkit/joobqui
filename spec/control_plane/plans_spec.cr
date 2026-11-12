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
