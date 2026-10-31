require "../../src/joobqui"
require "../api/support"

describe "CQL account persistence" do
  before_each { JoobQUI.migrate! }

  it "loads both sides of the token and recovery-code relationships, including ownerless tokens" do
    tag = Random::Secure.hex(6)
    account = JoobQUI::AccountService.new.create("relations-#{tag}@example.com", "rel#{tag}", "Passw0rd!rel1")
    other = JoobQUI::AccountService.new.create("other-#{tag}@example.com", "other#{tag}", "Passw0rd!rel1")
    repo = JoobQUI::TokenRepository.new
    mine = repo.create("mine-#{tag}", Random::Secure.hex(32), JoobQUI::Api::Role::Viewer, account.email, account.id, nil)
    theirs = repo.create("theirs-#{tag}", Random::Secure.hex(32), JoobQUI::Api::Role::Viewer, other.email, other.id, nil)
    ownerless = repo.create("legacy-#{tag}", Random::Secure.hex(32), JoobQUI::Api::Role::Viewer, "legacy", nil, nil)
    mfa = JoobQUI::PgMfaStore.new
    mfa.start_setup(account.id!, "sealed")
    mfa.enable(account.id!, "sealed", 1_i64, ["hash"])

    account.tokens.all.map(&.id!).should eq([mine.id])
    account.recovery_codes.all.map(&.code_hash).should eq(["hash"])
    account.recovery_codes.all.first.account.id.should eq(account.id)
    JoobQUI::TokenRecord.find!(mine.id).account.not_nil!.id.should eq(account.id)
    JoobQUI::TokenRecord.find!(ownerless.id).account.should be_nil
    other.recovery_codes.all.should be_empty
  ensure
    {mine, theirs, ownerless}.each { |token| JoobQUI::TokenRecord.find(token.id).try(&.delete!) if token }
    account.try(&.delete!)
    other.try(&.delete!)
  end

  it "preserves security fields changed after a profile was loaded" do
    tag = Random::Secure.hex(6)
    account = JoobQUI::AccountService.new.create("stale-#{tag}@example.com", "stale#{tag}", "Passw0rd!rel1")
    JOOBQ_DB.update.table(:accounts).set(mfa_enabled: true, mfa_secret: "sealed", mfa_last_step: 42_i64,
      oidc_issuer: "https://issuer.example", oidc_subject: tag, role_locked: true).where(id: account.id).commit
    account.username = "edited#{tag}"
    account.save.should be_true

    fresh = JoobQUI::AccountRecord.find!(account.id!)
    fresh.username.should eq("edited#{tag}")
    {fresh.mfa_enabled, fresh.mfa_secret, fresh.mfa_last_step}.should eq({true, "sealed", 42_i64})
    {fresh.oidc_issuer, fresh.oidc_subject, fresh.role_locked}.should eq({"https://issuer.example", tag, true})
  ensure
    account.try(&.delete!)
  end

  it "rolls back MFA state and replaced codes together when a code insert fails" do
    tag = Random::Secure.hex(6)
    account = JoobQUI::AccountService.new.create("rollback-#{tag}@example.com", "rollback#{tag}", "Passw0rd!rel1")
    mfa = JoobQUI::PgMfaStore.new
    mfa.start_setup(account.id!, "sealed")
    expect_raises(Exception) { mfa.enable(account.id!, "sealed", 1_i64, ["duplicate", "duplicate"]) }
    mfa.state(account.id!).should eq(JoobQUI::Api::Mfa::State.new(false, "sealed", nil))
    account.recovery_codes.all.should be_empty

    mfa.enable(account.id!, "sealed", 1_i64, ["original"])
    expect_raises(Exception) { mfa.replace_recovery(account.id!, ["duplicate", "duplicate"]) }
    mfa.recovery_hashes(account.id!).should eq(["original"])
  ensure
    account.try(&.delete!)
  end
end
