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

  it "slides only when asked to" do
    JoobQUI.session_sliding?(nil).should be_false
    JoobQUI.session_sliding?("false").should be_false
    JoobQUI.session_sliding?("maybe").should be_false
    JoobQUI.session_sliding?(" True ").should be_true
  end

  it "refuses a session secret under 32 characters in production, and says so" do
    problem = JoobQUI.session_secret_problem("too-short", "production").not_nil!
    problem.should contain("SESSION_SECRET")
    problem.should contain("32")
    problem.should contain("9 characters")

    JoobQUI.session_secret_problem("x" * 31, "production").should_not be_nil
    JoobQUI.session_secret_problem("x" * 32, "production").should be_nil
    JoobQUI.session_secret_problem(nil, "production").not_nil!.should contain("not set")
    JoobQUI.session_secret_problem("", " Production ").should_not be_nil
  end

  it "leaves short secrets alone outside production" do
    JoobQUI.session_secret_problem("short", "development").should be_nil
    JoobQUI.session_secret_problem("short", nil).should be_nil
    JoobQUI.session_secret_problem("short", "test").should be_nil
  end
end
