require "../../src/joobqui"
require "../api/support"

describe JoobQUI::AccountService do
  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    JOOBQ_DB.build # the tables; the application does this at startup (it only creates what is missing)
  end

  it "signs the account out everywhere when its password changes, and not for other edits" do
    service = JoobQUI::AccountService.new
    tag = Random.rand(1_000_000)
    account = JoobQUI::AccountRecord.new(email: "svc-#{tag}@example.com", username: "svc#{tag}", password: "Passw0rd!svc1")
    account.save
    account = JoobQUI::AccountRecord.find_by!(email: "svc-#{tag}@example.com") # saving does not hand back the id
    key = "joobqui:sessions-ended:#{account.id}"

    service.update(account.id.not_nil!, {:username => "renamed#{tag}"})
    ApiSpec.store.redis.exists(key).should eq(0)

    service.update(account.id.not_nil!, {:password => "An0ther!Passw0rd"})
    ApiSpec.store.redis.exists(key).should eq(1)

    account.delete!
  end

  it "stores the email trimmed and lower-cased, so the account can sign in, and refuses a second account for it" do
    service = JoobQUI::AccountService.new
    tag = Random.rand(1_000_000)
    email = "Svc-#{tag}@Example.com"

    begin
      service.create("  #{email} ", "svc#{tag}", "Passw0rd!svc1")
      account = JoobQUI::AccountRecord.find_by!(email: email.downcase)
      account.authenticate("Passw0rd!svc1").should be_true

      expect_raises(JoobQUI::AccountService::Error, /already registered/) { service.create(email.upcase, "other#{tag}", "Passw0rd!svc1") }
      expect_raises(JoobQUI::AccountService::Error, /uppercase/) { service.create("weak-#{tag}@example.com", "weak#{tag}", "weakpass1!") }
    ensure
      JoobQUI::AccountRecord.find_by(email: email.downcase).try(&.delete!)
    end
  end

  it "refuses a password bcrypt cannot take, instead of failing with a stack trace" do
    service = JoobQUI::AccountService.new
    tag = Random.rand(1_000_000)
    too_long = "Passw0rd!" + "x" * 64 # 73 bytes

    expect_raises(JoobQUI::AccountService::Error, /at most 72 bytes/) { service.create("long-#{tag}@example.com", "long#{tag}", too_long) }
    JoobQUI::AccountRecord.find_by(email: "long-#{tag}@example.com").should be_nil

    exactly = "Passw0rd!" + "x" * 63 # 72 bytes
    JoobQUI::AccountRecord.validate_password(exactly).should be_empty
  end

  it "recognises the database refusing a second row for one email, which two parallel sign-ups can cause" do
    tag = Random.rand(1_000_000)
    email = "twin-#{tag}@example.com"
    begin
      JoobQUI::AccountRecord.new(email: email, username: "twin#{tag}", password: "Passw0rd!svc1").save.should be_true

      error = nil.as(Exception?)
      begin
        JoobQUI::AccountRecord.new(email: email, username: "other#{tag}", password: "Passw0rd!svc1").save
      rescue ex
        error = ex
      end

      error.should_not be_nil
      JoobQUI::AccountService.unique_violation?(error.not_nil!).should be_true
      JoobQUI::AccountService.unique_violation?(Exception.new("connection lost")).should be_false
    ensure
      JoobQUI::AccountRecord.find_by(email: email).try(&.delete!)
    end
  end

  it "turns a refusal into the API's 422, through the credentials the console signs up with" do
    tag = Random.rand(1_000_000)

    error = expect_raises(JoobQUI::Api::Invalid, /uppercase/) { JoobQUI::AccountCredentials.new.sign_up("weak-#{tag}@example.com", "weak#{tag}", "weakpass1!") }

    error.http_status.should eq(422)
  end
end
