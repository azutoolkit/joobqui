require "./spec_helper"

describe "session settings" do
  it "lasts an hour by default, and is clamped to 5 minutes .. 1 day" do
    JoobQUI.session_timeout(nil).should eq(60.minutes)
    JoobQUI.session_timeout("").should eq(60.minutes)
    JoobQUI.session_timeout("soon").should eq(60.minutes)
    JoobQUI.session_timeout(" 90 ").should eq(90.minutes)
    JoobQUI.session_timeout("1").should eq(5.minutes)
    JoobQUI.session_timeout("0").should eq(5.minutes)
    JoobQUI.session_timeout("-30").should eq(5.minutes)
    JoobQUI.session_timeout("100000").should eq(1440.minutes)
  end

  it "has the configured lifetime (the specs run with the default)" do
    Session.config.timeout.should eq(JoobQUI.session_timeout)
  end

  it "refuses a session secret under 32 characters in production, and says so" do
    problem = JoobQUI.session_secret_problem("too-short", "production").not_nil!
    problem.should contain("SESSION_SECRET")
    problem.should contain("32")
    problem.should contain("9 characters")

    JoobQUI.session_secret_problem("x" * 31, "production").should_not be_nil
    JoobQUI.session_secret_problem("xy" * 16, "production").should be_nil
    JoobQUI.session_secret_problem(nil, "production").not_nil!.should contain("not set")
    JoobQUI.session_secret_problem("", " Production ").should_not be_nil
  end

  it "refuses a secret that is long enough but not random: one character repeated, or only spaces" do
    JoobQUI.session_secret_problem("a" * 40, "production").not_nil!.should contain("not random")
    JoobQUI.session_secret_problem(" " * 40, "production").not_nil!.should contain("not random")
    JoobQUI.session_secret_problem("ab" * 20, "production").should be_nil
  end

  it "leaves short secrets alone outside production" do
    JoobQUI.session_secret_problem("short", "development").should be_nil
    JoobQUI.session_secret_problem("short", nil).should be_nil
    JoobQUI.session_secret_problem("short", "test").should be_nil
  end

  it "checks a production deployment's mail and proxy settings, and refuses what could never work" do
    base = {"CRYSTAL_ENV" => "production"}

    refusals, warnings = JoobQUI.boot_problems(base, false)
    refusals.should be_empty
    warnings.join.should contain("JOOBQUI_CLIENT_IP_HEADER")
    warnings.join.should contain("password reset emails cannot be sent")

    refusals, _ = JoobQUI.boot_problems(base, true)
    refusals.join.should contain("JOOBQUI_REQUIRE_EMAIL_VERIFICATION")
    refusals, _ = JoobQUI.boot_problems(base.merge({"SMTP_HOST" => "smtp.example.org"}), true)
    refusals.should_not be_empty # the public address is missing too

    ready = base.merge({"SMTP_HOST" => "smtp.example.org", "JOOBQUI_PUBLIC_URL" => "https://q.example.org", "JOOBQUI_CLIENT_IP_HEADER" => "Fly-Client-IP"})
    JoobQUI.boot_problems(ready, true).should eq({[] of String, [] of String})
  end

  it "refuses and warns about nothing outside production" do
    JoobQUI.boot_problems({"CRYSTAL_ENV" => "development"}, true).should eq({[] of String, [] of String})
    JoobQUI.boot_problems({} of String => String, true).should eq({[] of String, [] of String})
  end
end
