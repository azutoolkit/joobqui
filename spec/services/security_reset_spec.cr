require "../../src/joobqui"
require "../../src/cli"
require "../api/support"

private alias Api = JoobQUI::Api

# A mailer that sends nothing.
private class QuietMailer < JoobQUI::EmailService
  def configured? : Bool
    true
  end

  def deliver_password_reset(email : String, username : String, link : String) : Nil
    @links << link
  end

  getter links = [] of String
end

# The one path that takes an account's sessions and tokens away when its credentials can no longer be trusted, the password
# reset, the factor reset (admin and command line), the single sign-on link and the erasure of an unconfirmed signup.
describe JoobQUI::SecurityReset do
  service = JoobQUI::AccountService.new
  tokens = JoobQUI::TokenRepository.new
  store = JoobQUI::PgMfaStore.new
  tag = 0
  clear = -> { JOOBQ_DB.exec_query { |connection| connection.exec("DELETE FROM tokens"); connection.exec("DELETE FROM accounts") } }
  make = ->(name : String, role : Api::Role) { service.create("#{name}-#{tag}@example.com", "#{name}#{tag}", "Passw0rd!adm1", role) }
  token_for = ->(owner : Int64, name : String) { tokens.create(name, Random::Secure.hex(32), Api::Role::Admin, "owner", owner, nil) }
  enrol = ->(id : Int64) { store.start_setup(id, "sealed"); store.enable(id, "sealed", 1_i64, ["h1", "h2"]) }

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    JoobQUI.migrate!
    clear.call
    tag = Random.rand(1_000_000)
    JoobQUI::MfaGate.clear
  end
  after_each { clear.call }

  it "revokes the tokens the account made, ends its sessions, and leaves other accounts' tokens alone" do
    owner = make.call("owner", Api::Role::Admin).id.not_nil!
    other = make.call("other", Api::Role::Admin).id.not_nil!
    mine = token_for.call(owner, "mine")
    theirs = token_for.call(other, "theirs")

    outcome = JoobQUI::SecurityReset.run(owner)

    outcome.should eq(JoobQUI::SecurityReset::Outcome.new(1, true))
    tokens.get(mine.id).not_nil!.status.should eq("revoked")
    tokens.get(theirs.id).not_nil!.status.should eq("active")
    ApiSpec.store.redis.exists("joobqui:sessions-ended:#{owner}").should eq(1)
  end

  it "is what a password reset does: the new password stands and the old tokens are gone" do
    account = make.call("reset", Api::Role::Admin)
    id = account.id.not_nil!
    token = token_for.call(id, "before-reset")
    mailer = QuietMailer.new
    ENV["JOOBQUI_PUBLIC_URL"] = "https://queues.example.com"
    recovery = JoobQUI::AccountRecovery.new(JoobQUI::AccountTokens.new(ApiSpec.store.redis), mailer)

    begin
      recovery.request_reset(account.email)
      recovery.reset_password(mailer.links.first.partition("#token=")[2], "Brand-N3w!pass")
    ensure
      ENV.delete("JOOBQUI_PUBLIC_URL")
    end

    tokens.get(token.id).not_nil!.status.should eq("revoked")
    ApiSpec.store.redis.exists("joobqui:sessions-ended:#{id}").should eq(1)
  end

  it "is what an admin's reset of a second factor does, and it drops the cached answer about the factor" do
    id = make.call("lost", Api::Role::Admin).id.not_nil!
    enrol.call(id)
    token = token_for.call(id, "before-mfa-reset")
    mfa = JoobQUI.mfa_service(store, Api::Notifications::SecretBox.new("a key for the specs"))
    JoobQUI::MfaGate.owes?(id, [Api::Role::Admin]).should be_false # remembered: the factor is on

    removed, ended = mfa.reset(id)

    {removed, ended}.should eq({true, true})
    tokens.get(token.id).not_nil!.status.should eq("revoked")
    JoobQUI::MfaGate.owes?(id, [Api::Role::Admin]).should be_true # forgotten at once, not after 30 seconds
  end

  it "is what the command line's factor reset does" do
    account = make.call("cli", Api::Role::Admin)
    id = account.id.not_nil!
    enrol.call(id)
    token = token_for.call(id, "before-cli-reset")

    JoobQUI::Cli.run(["accounts:mfa:reset", account.email], IO::Memory.new, IO::Memory.new).should eq(0)

    tokens.get(token.id).not_nil!.status.should eq("revoked")
  end

  it "reports an incomplete reset when the sessions cannot be ended" do
    id = make.call("down", Api::Role::Admin).id.not_nil!
    original = JoobQUI::SessionRevocations.source
    JoobQUI::SessionRevocations.source = -> { ::Redis::PooledClient.new(host: "127.0.0.1", port: 1, connect_timeout: 0.2.seconds, command_timeout: 0.2.seconds) }
    begin
      JoobQUI::SecurityReset.run(id).complete.should be_false
    ensure
      JoobQUI::SessionRevocations.source = original
    end
  end

  describe "linking an existing account to single sign-on" do
    it "takes the password, the second factor, the tokens and the sessions of an account someone may have prepared" do
      account = make.call("planted", Api::Role::Operator)
      id = account.id.not_nil!
      enrol.call(id)
      token = token_for.call(id, "planted-token")
      accounts = JoobQUI::SsoAccounts.new

      accounts.link_existing(id, "https://idp", "sub-1").should be_true

      found = JoobQUI::AccountRecord.find!(id)
      found.authenticate("Passw0rd!adm1").should be_false
      store.state(id).not_nil!.enabled.should be_false
      store.recovery_hashes(id).should be_empty
      tokens.get(token.id).not_nil!.status.should eq("revoked")
      ApiSpec.store.redis.exists("joobqui:sessions-ended:#{id}").should eq(1)
      accounts.by_subject("https://idp", "sub-1").not_nil!.id.should eq(id)
      accounts.link_existing(id, "https://idp", "sub-2").should be_false # it has a subject now
    end

    it "reads whether the account's address was confirmed" do
      id = service.create("unconfirmed-#{tag}@example.com", "unc#{tag}", "Passw0rd!adm1", verified: false).id.not_nil!
      JOOBQ_DB.exec_query { |connection| connection.exec("UPDATE accounts SET active = TRUE WHERE id = $1", id) }

      JoobQUI::SsoAccounts.new.by_email("unconfirmed-#{tag}@example.com").not_nil!.email_verified.should be_false
    end
  end

  describe "a role set by hand" do
    it "is locked by an admin's change and not by single sign-on's" do
      id = make.call("hand", Api::Role::Viewer).id.not_nil!
      other = make.call("root", Api::Role::Admin).id.not_nil!
      accounts = JoobQUI::SsoAccounts.new
      directory = JoobQUI::AccountDirectory.new

      accounts.change_role(id, Api::Role::Operator)
      JOOBQ_DB.exec_query { |db| db.scalar("SELECT role_locked FROM accounts WHERE id = $1", id).as(Bool) }.should be_false

      directory.change_role(id, Api::Role::Admin, locked: true)
      JOOBQ_DB.exec_query { |db| db.scalar("SELECT role_locked FROM accounts WHERE id = $1", id).as(Bool) }.should be_true
      JOOBQ_DB.exec_query { |db| db.scalar("SELECT role_locked FROM accounts WHERE id = $1", other).as(Bool) }.should be_false
    end
  end

  describe "erasing an account" do
    it "counts its address as confirmed, so an old confirmation link cannot switch an erased signup on" do
      id = service.create("signup-#{tag}@example.com", "sig#{tag}", "Passw0rd!adm1", verified: false).id.not_nil!
      make.call("keeper", Api::Role::Admin)

      JoobQUI::AccountGovernance.new.erase(id)

      JOOBQ_DB.exec_query { |db| db.scalar("SELECT email_verified FROM accounts WHERE id = $1", id).as(Bool) }.should be_true
      JOOBQ_DB.exec_query { |db| db.scalar("SELECT active FROM accounts WHERE id = $1", id).as(Bool) }.should be_false
    end
  end

  describe "the migrations" do
    it "take their lock before the missing tables are made, so two instances cannot race on them" do
      held = nil.as(Bool?)
      lock = JoobQUI::Migrations::LOCK
      JOOBQ_DB.exec_query do |connection|
        JoobQUI::Migrations.run(connection, -> do
          held = JOOBQ_DB.exec_query { |db| db.scalar("SELECT COUNT(*) FROM pg_locks WHERE locktype = 'advisory' AND granted AND ((classid::bigint << 32) | objid::bigint) = $1", lock).as(Int64) } > 0
          nil
        end)
      end

      held.should be_true
    end
  end
end
