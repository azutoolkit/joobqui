require "../../src/joobqui"
require "../../src/cli"
require "../api/support"

describe "the last active administrator" do
  service = JoobQUI::AccountService.new
  tag = 0

  clear = -> { JOOBQ_DB.exec_query { |connection| connection.exec("DELETE FROM accounts") } }
  make = ->(name : String, role : JoobQUI::Api::Role) { service.create("#{name}-#{tag}@example.com", "#{name}#{tag}", "Passw0rd!adm1", role) }
  role_of = ->(account : JoobQUI::AccountRecord) { JoobQUI::AccountRecord.find_by!(email: account.email).role }

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    JoobQUI.migrate!
    clear.call
    tag = Random.rand(1_000_000)
  end

  after_each { clear.call }

  it "cannot be demoted" do
    admin = make.call("root", JoobQUI::Api::Role::Admin)

    expect_raises(JoobQUI::AccountService::Error, /last active administrator/) { service.update(admin.id.not_nil!, {:role => "operator"}) }

    role_of.call(admin).should eq("admin")
  end

  it "cannot be deactivated, by an update or by delete" do
    admin = make.call("root", JoobQUI::Api::Role::Admin)

    expect_raises(JoobQUI::AccountService::Error, /last active administrator/) { service.update(admin.id.not_nil!, {:active => "false"}) }
    expect_raises(JoobQUI::AccountService::Error, /last active administrator/) { service.delete(admin.id.not_nil!) }

    JoobQUI::AccountRecord.find_by!(email: admin.email).active.should be_true
  end

  it "may change in other ways, and be re-saved as an admin" do
    admin = make.call("root", JoobQUI::Api::Role::Admin)

    service.update(admin.id.not_nil!, {:username => "renamed#{tag}", :role => "admin", :active => "true"}).username.should eq("renamed#{tag}")
  end

  it "may be demoted once another active administrator exists, and then the other is the last" do
    first = make.call("first", JoobQUI::Api::Role::Admin)
    second = make.call("second", JoobQUI::Api::Role::Admin)

    service.update(first.id.not_nil!, {:role => "viewer"})

    role_of.call(first).should eq("viewer")
    expect_raises(JoobQUI::AccountService::Error, /last active administrator/) { service.update(second.id.not_nil!, {:role => "operator"}) }
  end

  it "does not count an administrator who is switched off" do
    first = make.call("first", JoobQUI::Api::Role::Admin)
    second = make.call("second", JoobQUI::Api::Role::Admin)
    service.update(second.id.not_nil!, {:active => "false"}) # fine: the first is still there

    expect_raises(JoobQUI::AccountService::Error, /last active administrator/) { service.update(first.id.not_nil!, {:role => "viewer"}) }

    service.update(second.id.not_nil!, {:active => "true"}) # switching one on is always allowed
    service.update(first.id.not_nil!, {:role => "viewer"})
  end

  it "does not stop other accounts from being demoted or deactivated" do
    make.call("root", JoobQUI::Api::Role::Admin)
    operator = make.call("op", JoobQUI::Api::Role::Operator)

    service.update(operator.id.not_nil!, {:role => "viewer"})
    service.delete(operator.id.not_nil!)

    JoobQUI::AccountRecord.find_by!(email: operator.email).active.should be_false
  end

  it "stays when two administrators are demoted at the same moment" do
    admins = [make.call("one", JoobQUI::Api::Role::Admin), make.call("two", JoobQUI::Api::Role::Admin)]
    answers = Channel(Bool).new

    admins.each do |admin|
      spawn do
        service.update(admin.id.not_nil!, {:role => "operator"})
        answers.send(true)
      rescue JoobQUI::AccountService::Error
        answers.send(false)
      rescue ex
        puts "UNEXPECTED #{ex.class}: #{ex.message}"
        answers.send(false)
      end
    end

    [answers.receive, answers.receive].count(true).should eq(1)
    JoobQUI::AccountRecord.where(role: "admin").all.size.should eq(1)
  end

  it "is protected on the command line too" do
    admin = make.call("root", JoobQUI::Api::Role::Admin)
    stdout, stderr = IO::Memory.new, IO::Memory.new

    JoobQUI::Cli.run(["accounts:role", admin.email, "viewer"], stdout, stderr).should eq(1)

    stderr.to_s.should contain("last active administrator")
    role_of.call(admin).should eq("admin")
  end
end
