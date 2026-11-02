require "../src/joobqui"
require "../src/cli/self_hosted_cli"
require "./api/support"

describe JoobQUI::Cli do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    JoobQUI.migrate! # the tables and migrations; the application does this at startup
  end

  after_each { ENV.delete("JOOBQUI_ACCOUNT_PASSWORD") }

  it "knows what is meant as a task: anything shaped like task:name, so a typo is not mistaken for a server start" do
    JoobQUI::Cli.task?(["accounts:create", "a@example.com", "abc"]).should be_true
    JoobQUI::Cli.task?(["invites:create"]).should be_true
    JoobQUI::Cli.task?(["accounts:creat"]).should be_true
    JoobQUI::Cli.task?(["--worker"]).should be_false
    JoobQUI::Cli.task?([] of String).should be_false

    stdout, stderr = IO::Memory.new, IO::Memory.new
    JoobQUI::Cli.run(["accounts:creat"], stdout, stderr).should eq(1)
    stderr.to_s.should contain("Unknown task")
  end

  it "creates an account that can sign in, with the password taken from the environment" do
    tag = Random.rand(1_000_000)
    email = "Cli-#{tag}@Example.com"
    ENV["JOOBQUI_ACCOUNT_PASSWORD"] = "Passw0rd!cli1"
    stdout, stderr = IO::Memory.new, IO::Memory.new

    begin
      JoobQUI::Cli.run(["accounts:create", email, "cli#{tag}"], stdout, stderr).should eq(0)

      stdout.to_s.should contain("cli-#{tag}@example.com")
      account = JoobQUI::AccountRecord.find_by!(email: email.downcase)
      account.authenticate("Passw0rd!cli1").should be_true
      account.active.should be_true
    ensure
      JoobQUI::AccountRecord.find_by(email: email.downcase).try(&.delete!)
    end
  end

  it "says why an account was not created, and exits with 1" do
    tag = Random.rand(1_000_000)
    stdout, stderr = IO::Memory.new, IO::Memory.new

    ENV["JOOBQUI_ACCOUNT_PASSWORD"] = "weakpass"
    JoobQUI::Cli.run(["accounts:create", "weak-#{tag}@example.com", "weak#{tag}"], stdout, stderr).should eq(1)
    stderr.to_s.should contain("uppercase")
    JoobQUI::AccountRecord.find_by(email: "weak-#{tag}@example.com").should be_nil

    ENV["JOOBQUI_ACCOUNT_PASSWORD"] = "Passw0rd!" + "x" * 80
    JoobQUI::Cli.run(["accounts:create", "long-#{tag}@example.com", "long#{tag}"], stdout, stderr).should eq(1) # bcrypt would refuse it with a stack trace
    stderr.to_s.should contain("at most 72 bytes")

    JoobQUI::Cli.run(["accounts:create", "only-an-email@example.com"], stdout, stderr).should eq(1)
    stderr.to_s.should contain("needs an email and a username")
  end

  it "has no password to use without a terminal or JOOBQUI_ACCOUNT_PASSWORD" do
    pending!("this run has a terminal, which the task would ask") if STDIN.tty?
    stdout, stderr = IO::Memory.new, IO::Memory.new

    JoobQUI::Cli.run(["accounts:create", "nobody@example.com", "nobody"], stdout, stderr).should eq(1)

    stderr.to_s.should contain("No password")
  end

  it "refuses a second account for the same email" do
    tag = Random.rand(1_000_000)
    ENV["JOOBQUI_ACCOUNT_PASSWORD"] = "Passw0rd!cli1"
    stdout, stderr = IO::Memory.new, IO::Memory.new

    begin
      JoobQUI::Cli.run(["accounts:create", "dup-#{tag}@example.com", "dup#{tag}"], stdout, stderr).should eq(0)

      JoobQUI::Cli.run(["accounts:create", "dup-#{tag}@example.com", "other#{tag}"], stdout, stderr).should eq(1)

      stderr.to_s.should contain("already registered")
    ensure
      JoobQUI::AccountRecord.find_by(email: "dup-#{tag}@example.com").try(&.delete!)
    end
  end

  it "prints an invite code that works once, for a number of days between 1 and 365" do
    stdout, stderr = IO::Memory.new, IO::Memory.new

    JoobQUI::Cli.run(["invites:create", "2"], stdout, stderr).should eq(0)

    code = stdout.to_s.strip
    code.size.should eq(32)
    stderr.to_s.should contain("2 days")
    invites = JoobQUI::Api::Invites.new(ApiSpec.store.redis)
    invites.claim(code).should_not be_nil
    invites.claim(code).should be_nil

    ["soon", "0", "366", "99999"].each do |days|
      JoobQUI::Cli.run(["invites:create", days], stdout, stderr).should eq(1)
    end
  end

  it "creates an account with the role it is asked for, refuses an unknown role, and changes a role" do
    tag = Random.rand(1_000_000)
    email = "role-#{tag}@example.com"
    ENV["JOOBQUI_ACCOUNT_PASSWORD"] = "Passw0rd!cli1"
    stdout, stderr = IO::Memory.new, IO::Memory.new

    begin
      JoobQUI::Cli.run(["accounts:create", email, "role#{tag}", "--role", "viewer"], stdout, stderr).should eq(0)
      account = JoobQUI::AccountRecord.find_by!(email: email)
      account.access.should eq(JoobQUI::Api::Role::Viewer)

      JoobQUI::Cli.run(["accounts:role", email.upcase, "admin"], stdout, stderr).should eq(0)
      JoobQUI::AccountRecord.find_by!(email: email).access.should eq(JoobQUI::Api::Role::Admin)
      ApiSpec.store.redis.exists("joobqui:sessions-ended:#{account.id}").should eq(1) # its sessions ended

      JoobQUI::Cli.run(["accounts:role", email, "root"], stdout, stderr).should eq(1)
      JoobQUI::Cli.run(["accounts:create", "x-#{tag}@example.com", "x#{tag}", "--role", "root"], stdout, stderr).should eq(1)
      stderr.to_s.should contain("Unknown role")
      JoobQUI::Cli.run(["accounts:role", "nobody-#{tag}@example.com", "admin"], stdout, stderr).should eq(1)
    ensure
      JoobQUI::AccountRecord.find_by(email: email).try(&.delete!)
    end
  end

  it "makes invites that carry a role" do
    stdout, stderr = IO::Memory.new, IO::Memory.new

    JoobQUI::Cli.run(["invites:create", "--role", "operator", "3"], stdout, stderr).should eq(0)

    JoobQUI::Api::Invites.new(ApiSpec.store.redis).claim(stdout.to_s.strip).not_nil!.role.should eq(JoobQUI::Api::Role::Operator)
    stderr.to_s.should contain("operator")
  end
end
