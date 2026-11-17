require "log/spec"
require "../../src/joobqui"
require "../api/support"

# What the recovery code logged while the block ran.
def logged_by_recovery(& : ->) : String
  text = ""
  Log.capture("joobqui.recovery") do |logs|
    yield
    text = logs.@entries.map(&.message).join("\n")
  end
  text
end

# A mailer that keeps what it was asked to send instead of talking to a server.
class CapturingMailer < JoobQUI::EmailService
  getter sent = [] of {String, String, String}
  property ready = true

  def configured? : Bool
    ready
  end

  def deliver_password_reset(email : String, username : String, link : String) : Nil
    sent << {"reset", email, link}
  end

  def deliver_email_verification(email : String, username : String, link : String) : Nil
    sent << {"verify", email, link}
  end
end

describe JoobQUI::AccountRecovery do
  mailer = CapturingMailer.new
  tag = 0
  email = ""
  recovery = -> { JoobQUI::AccountRecovery.new(JoobQUI::AccountTokens.new(ApiSpec.store.redis), mailer) }
  token_keys = -> { ApiSpec.store.redis.keys("#{JoobQUI::AccountTokens::PREFIX}*").map(&.as(String)) }
  token_of = ->(link : String) { link.partition("#token=")[2] }

  before_each do
    pending!("Redis not reachable") unless ApiSpec.redis_up?
    ApiSpec.reset
    JoobQUI.migrate!
    ENV["JOOBQUI_PUBLIC_URL"] = "https://queues.example.com/"
    mailer.sent.clear
    mailer.ready = true
    tag = Random.rand(1_000_000)
    email = "rec-#{tag}@example.com"
  end

  after_each do
    ENV.delete("JOOBQUI_PUBLIC_URL")
    JoobQUI::AccountRecord.find_by(email: email).try(&.delete!)
  end

  make = ->(verified : Bool) { JoobQUI::AccountService.new.create(email, "rec#{tag}", "Passw0rd!old1", verified: verified) }

  describe "password reset" do
    it "mails a link to the account, keeps only a hash of the token, and lets it expire in 30 minutes" do
      make.call(true)

      recovery.call.request_reset(" #{email.upcase} ")

      kind, to, link = mailer.sent.first
      {kind, to}.should eq({"reset", email})
      link.should start_with("https://queues.example.com/ui/reset#token=") # in the fragment, so no server or proxy log sees it
      token = token_of.call(link)
      token.size.should eq(64)
      keys = token_keys.call
      keys.size.should eq(1)
      keys.first.should_not contain(token)
      ApiSpec.store.redis.pttl(keys.first).as(Int64).should be_close(30 * 60 * 1000, 5_000)
    end

    it "does nothing, quietly, for an unknown address and for an account that is switched off" do
      recovery.call.request_reset("nobody-#{tag}@example.com")
      mailer.sent.should be_empty
      token_keys.call.should be_empty

      switched_off = make.call(true)
      JoobQUI::AccountService.new.update(switched_off.id.not_nil!, {:active => "false"})
      recovery.call.request_reset(email)
      mailer.sent.should be_empty
      token_keys.call.should be_empty
    end

    it "lets the owner of an address still waiting for confirmation reset its password, which activates the account and ends the old password" do
      # Someone else signed up with this address and a password of their own; its owner cannot verify with that password
      # (the link asks for it), so the way in is a reset: the link proves the inbox and the password becomes theirs.
      make.call(false)
      recovery.call.request_reset(email)
      token = token_of.call(mailer.sent.first[2])

      recovery.call.reset_password(token, "Owner-N3w!pass")

      account = JoobQUI::AccountRecord.find_by!(email: email)
      {account.active, account.email_verified}.should eq({true, true})
      account.authenticate("Owner-N3w!pass").should be_true
      account.authenticate("Passw0rd!old1").should be_false
    end

    it "says in the log that no email was sent when SMTP is not configured, and never logs the token" do
      make.call(true)
      mailer.ready = false

      text = logged_by_recovery { recovery.call.request_reset(email) }

      mailer.sent.should be_empty
      token_keys.call.size.should eq(1)
      text.should contain("No email was sent")
      text.should_not contain("#token=")
    end

    it "does not log the token or the link when the mail goes out either" do
      make.call(true)

      text = logged_by_recovery { recovery.call.request_reset(email) }

      token = token_of.call(mailer.sent.first[2])
      text.should_not contain(token)
    end

    it "logs a failing mail server and still gives the caller nothing to see" do
      make.call(true)
      failing = FailingMailer.new

      text = logged_by_recovery { JoobQUI::AccountRecovery.new(JoobQUI::AccountTokens.new(ApiSpec.store.redis), failing).request_reset(email) }

      text.should contain("could not be sent")
    end

    it "does not mail without a public address to build the link from" do
      make.call(true)
      ENV.delete("JOOBQUI_PUBLIC_URL")

      text = logged_by_recovery { recovery.call.request_reset(email) }

      mailer.sent.should be_empty
      text.should contain("JOOBQUI_PUBLIC_URL")
    end

    it "sets the new password with the link, ends the account's sessions, and works once" do
      account = make.call(true)
      recovery.call.request_reset(email)
      token = token_of.call(mailer.sent.first[2])

      recovery.call.reset_password(token, "Brand-N3w!pass")

      JoobQUI::AccountRecord.find_by!(email: email).authenticate("Brand-N3w!pass").should be_true
      ApiSpec.store.redis.exists("joobqui:sessions-ended:#{account.id}").should eq(1)
      token_keys.call.should be_empty
      expect_raises(JoobQUI::AccountRecovery::InvalidToken) { recovery.call.reset_password(token, "An0ther!pass1") }
      JoobQUI::AccountRecord.find_by!(email: email).authenticate("Brand-N3w!pass").should be_true
    end

    it "refuses a weak password but keeps the link usable" do
      make.call(true)
      recovery.call.request_reset(email)
      token = token_of.call(mailer.sent.first[2])

      expect_raises(JoobQUI::AccountService::Error, /uppercase/) { recovery.call.reset_password(token, "weakpass1!") }

      recovery.call.reset_password(token, "Brand-N3w!pass")
      JoobQUI::AccountRecord.find_by!(email: email).authenticate("Brand-N3w!pass").should be_true
    end

    it "lets exactly one of many simultaneous tries use the token" do
      make.call(true)
      recovery.call.request_reset(email)
      token = token_of.call(mailer.sent.first[2])
      answers = Channel(String).new

      10.times do |i|
        spawn do
          recovery.call.reset_password(token, "Winner#{i}!pass")
          answers.send("won")
        rescue JoobQUI::AccountRecovery::InvalidToken
          answers.send("refused")
        rescue ex
          answers.send("error: #{ex.message}")
        end
      end
      results = Array.new(10) { answers.receive }

      results.count("won").should eq(1)
      results.count("refused").should eq(9)
    end

    it "refuses a token the account's password has outlived, and one that expired, or that is unknown" do
      account = make.call(true)
      recovery.call.request_reset(email)
      old = token_of.call(mailer.sent.first[2])
      JoobQUI::AccountService.new.update(account.id.not_nil!, {:password => "Chang3d!elsewhere"})

      expect_raises(JoobQUI::AccountRecovery::InvalidToken) { recovery.call.reset_password(old, "Brand-N3w!pass") }

      recovery.call.request_reset(email)
      fresh = token_of.call(mailer.sent.last[2])
      ApiSpec.store.redis.pexpire(token_keys.call.first, 1)
      sleep 20.milliseconds
      expect_raises(JoobQUI::AccountRecovery::InvalidToken) { recovery.call.reset_password(fresh, "Brand-N3w!pass") }
      expect_raises(JoobQUI::AccountRecovery::InvalidToken) { recovery.call.reset_password("0" * 64, "Brand-N3w!pass") }
      JoobQUI::AccountRecord.find_by!(email: email).authenticate("Chang3d!elsewhere").should be_true
    end

    it "does not take a verification token for a reset token" do
      account = make.call(false)
      recovery.call.send_verification(account)
      token = token_of.call(mailer.sent.first[2])

      expect_raises(JoobQUI::AccountRecovery::InvalidToken) { recovery.call.reset_password(token, "Brand-N3w!pass") }
    end

    it "gives the token back when the change fails for a reason that is not the token's" do
      account = make.call(true)
      recovery.call.request_reset(email)
      token = token_of.call(mailer.sent.first[2])
      JoobQUI::AccountRecord.find_by!(email: email).tap { |record| record.username = "x"; record.save } # an account that cannot be saved as it is

      expect_raises(JoobQUI::AccountService::Error, /Username/) { recovery.call.reset_password(token, "Brand-N3w!pass") }
      token_keys.call.size.should eq(1)

      JoobQUI::AccountRecord.find_by!(email: email).tap { |record| record.username = "rec#{tag}"; record.save }
      recovery.call.reset_password(token, "Brand-N3w!pass")
      JoobQUI::AccountRecord.find_by!(email: email).authenticate("Brand-N3w!pass").should be_true
    end
  end

  describe "email verification" do
    it "creates an inactive, unverified account, and activates it when the link is followed" do
      account = make.call(false)
      account.active.should be_false
      account.email_verified.should be_false

      recovery.call.send_verification(account)
      kind, to, link = mailer.sent.first
      {kind, to}.should eq({"verify", email})
      link.should start_with("https://queues.example.com/ui/verify#token=")
      ApiSpec.store.redis.pttl(token_keys.call.first).as(Int64).should be_close(24 * 3600 * 1000, 5_000)

      recovery.call.verify_email(token_of.call(link), "Passw0rd!old1")

      confirmed = JoobQUI::AccountRecord.find_by!(email: email)
      confirmed.active.should be_true
      confirmed.email_verified.should be_true
      expect_raises(JoobQUI::AccountRecovery::InvalidToken) { recovery.call.verify_email(token_of.call(link), "Passw0rd!old1") }
    end

    it "activates nothing for someone who does not know the sign-up password, and keeps the link usable" do
      # Someone signed up with another person's address and a password of their own: the owner following the mailed link
      # does not know it, so the link must not hand the account over.
      account = make.call(false)
      recovery.call.send_verification(account)
      token = token_of.call(mailer.sent.first[2])

      expect_raises(JoobQUI::AccountRecovery::WrongPassword) { recovery.call.verify_email(token, "Another-Passw0rd!") }
      expect_raises(JoobQUI::AccountRecovery::WrongPassword) { recovery.call.verify_email(token, "") }
      pending = JoobQUI::AccountRecord.find_by!(email: email)
      {pending.active, pending.email_verified}.should eq({false, false})

      recovery.call.verify_email(token, "Passw0rd!old1")
      confirmed = JoobQUI::AccountRecord.find_by!(email: email)
      {confirmed.active, confirmed.email_verified}.should eq({true, true})
    end

    it "answers a password too long for bcrypt like a wrong one, and keeps the link usable" do
      account = make.call(false)
      recovery.call.send_verification(account)
      token = token_of.call(mailer.sent.first[2])

      expect_raises(JoobQUI::AccountRecovery::WrongPassword) { recovery.call.verify_email(token, "x" * 73) }
      recovery.call.verify_email(token, "Passw0rd!old1")
      JoobQUI::AccountRecord.find_by!(email: email).active.should be_true
    end

    it "lets only one of many simultaneous tries use the link" do
      account = make.call(false)
      recovery.call.send_verification(account)
      token = token_of.call(mailer.sent.first[2])
      answers = Channel(Bool).new

      10.times { spawn { answers.send((recovery.call.verify_email(token, "Passw0rd!old1"); true)) rescue answers.send(false) } }

      Array.new(10) { answers.receive }.count(true).should eq(1)
    end

    it "keeps an account off that an administrator switched off before the link was followed" do
      account = make.call(false)
      recovery.call.send_verification(account)
      JoobQUI::AccountService.new.update(account.id.not_nil!, {:active => "false"})

      expect_raises(JoobQUI::AccountRecovery::InvalidToken) { recovery.call.verify_email(token_of.call(mailer.sent.first[2]), "Passw0rd!old1") }
      JoobQUI::AccountRecord.find_by!(email: email).active.should be_false
    end

    it "makes accounts from the command line and from invites verified and active" do
      account = JoobQUI::AccountService.new.create(email, "rec#{tag}", "Passw0rd!old1")

      account.active.should be_true
      account.email_verified.should be_true
    end

    it "reads JOOBQUI_REQUIRE_EMAIL_VERIFICATION: off unless asked for, and a typo is off" do
      JoobQUI::AccountRecovery.verification_required?(nil).should be_false
      JoobQUI::AccountRecovery.verification_required?("").should be_false
      JoobQUI::AccountRecovery.verification_required?("false").should be_false
      JoobQUI::AccountRecovery.verification_required?(" TRUE ").should be_true
      JoobQUI::AccountRecovery.verification_required?("1").should be_true
      JoobQUI::AccountRecovery.verification_required?("ture").should be_false
    end

    it "signs up through the console's credentials as an inactive account and mails nothing without SMTP" do
      JoobQUI::Api::Background.inline = true
      begin
        JoobQUI::AccountCredentials.new.sign_up_unverified(email, "rec#{tag}", "Passw0rd!old1")
      ensure
        JoobQUI::Api::Background.inline = false
      end

      JoobQUI::AccountRecord.find_by!(email: email).active.should be_false
    end
  end

  describe "unconfirmed accounts" do
    age = ->(id : Int64?, by : Time::Span) do
      JoobQUI::AccountRecord.update!(id.not_nil!, created_at: Time.utc - by)
    end

    it "mails a new link on request, for an account still waiting, and for nobody else" do
      account = make.call(false)

      recovery.call.resend_verification(" #{email.upcase} ")
      recovery.call.resend_verification("nobody-#{tag}@example.com")

      mailer.sent.map { |kind, to, _| {kind, to} }.should eq([{"verify", email}])
      recovery.call.verify_email(token_of.call(mailer.sent.first[2]), "Passw0rd!old1")
      recovery.call.resend_verification(email) # confirmed now
      mailer.sent.size.should eq(1)
      account.email_verified.should be_false # the value read before confirming
    end

    it "does not resend to an account an administrator switched off" do
      account = make.call(false)
      JoobQUI::AccountService.new.update(account.id.not_nil!, {:active => "false"})

      recovery.call.resend_verification(email)

      mailer.sent.should be_empty
    end

    it "lets a fresh sign-up replace an unconfirmed account once its link has expired, and not before" do
      old = make.call(false)

      expect_raises(JoobQUI::AccountService::Error, /already registered/) { make.call(false) }

      age.call(old.id, 3.days)
      fresh = JoobQUI::AccountService.new.create(email, "other#{tag}", "Passw0rd!new1", verified: false)

      fresh.id.should_not eq(old.id)
      fresh.username.should eq("other#{tag}")
      expect_raises(JoobQUI::AccountRecovery::InvalidToken) do # the old link points at a row that is gone
        recovery.call.send_verification(old)
        recovery.call.verify_email(token_of.call(mailer.sent.last[2]), "Passw0rd!old1")
      end
    end

    it "never replaces a confirmed account or one an administrator switched off, however old" do
      confirmed = make.call(true)
      age.call(confirmed.id, 3.days)
      expect_raises(JoobQUI::AccountService::Error, /already registered/) { make.call(false) }

      JoobQUI::AccountService.new.update(confirmed.id.not_nil!, {:active => "false"})
      expect_raises(JoobQUI::AccountService::Error, /already registered/) { make.call(false) }

      JoobQUI::AccountRecord.find_by!(email: email).active.should be_false
    end

    it "lets an administrator's switch-off between the click and the update win" do
      account = make.call(false)
      recovery.call.send_verification(account)
      JoobQUI::AccountRecord.update!(account.id!, email_verified: true) # what the switch-off records

      expect_raises(JoobQUI::AccountRecovery::InvalidToken) { recovery.call.verify_email(token_of.call(mailer.sent.first[2]), "Passw0rd!old1") }

      JoobQUI::AccountRecord.find_by!(email: email).active.should be_false
    end
  end

  describe "when the sessions cannot be ended after a reset" do
    it "reports it, after a retry, and leaves the new password in place" do
      make.call(true)
      recovery.call.request_reset(email)
      token = token_of.call(mailer.sent.first[2])
      original = JoobQUI::SessionRevocations.source
      JoobQUI::SessionRevocations.source = -> { ::Redis::PooledClient.new(host: "127.0.0.1", port: 1, connect_timeout: 0.2.seconds, command_timeout: 0.2.seconds) }

      begin
        expect_raises(JoobQUI::AccountRecovery::SessionsNotEnded) { recovery.call.reset_password(token, "Brand-N3w!pass") }
      ensure
        JoobQUI::SessionRevocations.source = original
      end

      JoobQUI::AccountRecord.find_by!(email: email).authenticate("Brand-N3w!pass").should be_true
      expect_raises(JoobQUI::AccountRecovery::InvalidToken) { recovery.call.reset_password(token, "An0ther!pass1") } # the link stays used
    end

    it "is a distinct 503 for the console" do
      error = JoobQUI::Api::SessionsNotEnded.new

      error.http_status.should eq(503)
      error.code.should eq("sessions_not_ended")
      error.message.to_s.should contain("new password reset")
    end
  end

  describe "through the console's credentials" do
    it "answers a reset request for an unknown address the way it does for a known one: with nothing, and at once" do
      credentials = JoobQUI::AccountCredentials.new

      credentials.request_password_reset("nobody-#{tag}@example.com").should be_nil
      credentials.request_password_reset("not an email").should be_nil
    end

    it "turns a bad token or a weak password into the API's 422" do
      credentials = JoobQUI::AccountCredentials.new

      expect_raises(JoobQUI::Api::Invalid, /not valid or has expired/) { credentials.reset_password("0" * 64, "Brand-N3w!pass") }
      expect_raises(JoobQUI::Api::Invalid, /uppercase/) { credentials.reset_password("0" * 64, "weakpass1!") }
      expect_raises(JoobQUI::Api::Invalid, /not valid or has expired/) { credentials.verify_email("0" * 64, "Passw0rd!old1") }
    end
  end
end

class FailingMailer < CapturingMailer
  def deliver_password_reset(email : String, username : String, link : String) : Nil
    raise "connection refused"
  end
end
