require "./spec_helper"

# A valid licence verification key ring, so production boot checks on an otherwise-ready config are clean.
LICENSE_PUBLIC_KEYS_JSON = {"boot-test" => OpenSSL::PKey::RSA.new(2048).public_key.to_pem}.to_json

describe "JOOBQUI_WORKFLOW_SCHEDULER" do
  it "is on for true, 1, yes and on, and off for anything else (a typo is off, and said)" do
    {"true", "1", "YES", " on "}.each { |value| JoobQUI.workflow_scheduler?(value).should be_true }
    {nil, "", "false", "0", "no", "off", "tru", "enabled"}.each { |value| JoobQUI.workflow_scheduler?(value).should be_false }
  end
end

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

  it "does not ask a --worker for a session secret, which has no sessions; the web process still needs one" do
    JoobQUI.session_secret_exempt?(["--worker"]).should be_true
    JoobQUI.session_secret_exempt?([] of String).should be_false
    JoobQUI.session_secret_exempt?(["accounts:create", "a@b", "c"]).should be_false
    # The check as it runs at start-up, in production, without SESSION_SECRET (a small stdlib-only program).
    source = File.expand_path("support/secret_check_worker.cr", __DIR__)
    env = {"CRYSTAL_ENV" => "production", "SESSION_SECRET" => nil, "DATABASE_URL" => nil, "FLY_APP_NAME" => nil}
    binary = File.tempname("secret-check")
    built = IO::Memory.new
    Process.run("crystal", ["build", "--no-debug", "-o", binary, source], output: built, error: built).success?.should be_true, built.to_s
    worker = IO::Memory.new
    Process.run(binary, ["--worker"], env: env, output: worker, error: worker).success?.should be_true
    worker.to_s.should contain("started")
    web = IO::Memory.new
    Process.run(binary, [] of String, env: env, output: web, error: web).exit_code.should eq(1)
    web.to_s.should contain("SESSION_SECRET is not set")
  ensure
    binary.try { |path| File.delete?(path) }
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

    ready = base.merge({"SMTP_HOST" => "smtp.example.org", "SMTP_USERNAME" => "mailer", "JOOBQUI_PUBLIC_URL" => "https://q.example.org",
                        "JOOBQUI_CLIENT_IP_HEADER" => "Fly-Client-IP", "JOOBQUI_SDK_TOKEN" => "ab" * 20,
                        "JOOBQUI_LICENSE_PUBLIC_KEYS" => LICENSE_PUBLIC_KEYS_JSON})
    JoobQUI.boot_problems(ready, true).should eq({[] of String, [] of String})
  end

  it "warns (never refuses) when no licence verification keys are configured in production" do
    base = {"CRYSTAL_ENV" => "production", "JOOBQUI_SDK_TOKEN" => "ab" * 20, "SMTP_HOST" => "smtp.example.org",
            "SMTP_USERNAME" => "mailer", "JOOBQUI_PUBLIC_URL" => "https://q.example.org", "JOOBQUI_CLIENT_IP_HEADER" => "Fly-Client-IP"}
    refusals, warnings = JoobQUI.boot_problems(base, false)
    refusals.should be_empty
    warnings.join.should contain("no licence verification key compiled in")
    # With a key ring supplied, the warning goes away.
    JoobQUI.boot_problems(base.merge({"JOOBQUI_LICENSE_PUBLIC_KEYS" => LICENSE_PUBLIC_KEYS_JSON}), false).should eq({[] of String, [] of String})
    # A broken trust root refuses rather than silently running unlicensed.
    refusals, _ = JoobQUI.boot_problems(base.merge({"JOOBQUI_LICENSE_PUBLIC_KEYS" => "{not valid json"}), false)
    refusals.join.should contain("JOOBQUI_LICENSE_PUBLIC_KEYS")
  end

  it "ignores JOOBQUI_LICENSE_DEV_BYPASS in a build without the dev_bypass flag, and still catches a weak SDK token" do
    base = {"CRYSTAL_ENV" => "production", "JOOBQUI_SDK_TOKEN" => "ab" * 20, "JOOBQUI_LICENSE_PUBLIC_KEYS" => LICENSE_PUBLIC_KEYS_JSON}

    # The shipped binary is built without -Ddev_bypass, so the env var raises no refusal (the escape hatch is absent).
    refusals, _ = JoobQUI.boot_problems(base.merge({"JOOBQUI_LICENSE_DEV_BYPASS" => "true"}), false)
    refusals.join.should_not contain("JOOBQUI_LICENSE_DEV_BYPASS")
    refusals, _ = JoobQUI.boot_problems(base.merge({"JOOBQUI_SDK_TOKEN" => "short-token"}), false)
    refusals.join.should contain("JOOBQUI_SDK_TOKEN is too weak")
    refusals, _ = JoobQUI.boot_problems(base.merge({"JOOBQUI_SDK_TOKEN" => "x" * 40}), false)
    refusals.join.should contain("JOOBQUI_SDK_TOKEN is too weak")
    refusals, warnings = JoobQUI.boot_problems(base.reject("JOOBQUI_SDK_TOKEN"), false)
    refusals.should be_empty
    warnings.join.should contain("JOOBQUI_SDK_TOKEN is not set")
    JoobQUI.boot_problems({"CRYSTAL_ENV" => "development", "JOOBQUI_LICENSE_DEV_BYPASS" => "true"}, false).should eq({[] of String, [] of String})
  end

  it "refuses and warns about nothing outside production" do
    JoobQUI.boot_problems({"CRYSTAL_ENV" => "development"}, true).should eq({[] of String, [] of String})
    JoobQUI.boot_problems({} of String => String, true).should eq({[] of String, [] of String})
  end

  it "uses the same test for mail as the sender does: a real host and a user name" do
    JoobQUI::EmailService.ready?("smtp.example.org", "mailer").should be_true
    JoobQUI::EmailService.ready?("smtp.example.org", "").should be_false
    JoobQUI::EmailService.ready?("smtp.example.org", nil).should be_false
    JoobQUI::EmailService.ready?("smtp.example.com", "mailer").should be_false # the placeholder
    JoobQUI::EmailService.ready?(nil, "mailer").should be_false
    refusals, _ = JoobQUI.boot_problems({"CRYSTAL_ENV" => "production", "SMTP_HOST" => "smtp.example.org", "JOOBQUI_PUBLIC_URL" => "https://q.example.org"}, true)
    refusals.join.should contain("SMTP_USERNAME")
  end
end

describe "database pool settings" do
  it "gives DATABASE_URL a bounded pool unless the URL or the environment says otherwise" do
    url = URI.parse(JoobQUI.database_url({"DATABASE_URL" => "postgres://u@db/app"}))
    url.query_params["max_pool_size"].should eq("20")
    url.query_params["max_idle_pool_size"].should eq("10")
    url.query_params["checkout_timeout"].should eq("5.0")
    url.query_params["initial_pool_size"].should eq("0") # connect on first use, inside the boot retry, not at load

    own = URI.parse(JoobQUI.database_url({"DATABASE_URL" => "postgres://u@db/app?max_pool_size=7&sslmode=require", "JOOBQUI_DB_POOL_SIZE" => "50"}))
    own.query_params["max_pool_size"].should eq("7") # the URL wins
    own.query_params["sslmode"].should eq("require")
    own.query_params["max_idle_pool_size"].should eq("10")

    URI.parse(JoobQUI.database_url({"DATABASE_URL" => "postgres://u@db/app", "JOOBQUI_DB_POOL_SIZE" => "50", "JOOBQUI_DB_IDLE_POOL_SIZE" => "3"})).query_params["max_pool_size"].should eq("50")
    URI.parse(JoobQUI.database_url({"DATABASE_URL" => "postgres://u@db/app", "JOOBQUI_DB_POOL_SIZE" => "1"})).query_params["max_pool_size"].should eq("2")
  end
end

describe JoobQUI::Boot do
  it "tries again after a failure that is about reaching a server, and returns what the block finally gives" do
    attempts = 0
    value = JoobQUI::Boot.retry("a spec", 5.seconds, 1.millisecond) do
      attempts += 1
      raise Socket::ConnectError.new("refused") if attempts < 3
      "up"
    end

    {value, attempts}.should eq({"up", 3})
  end

  it "does not hide a failure that is not about reaching a server" do
    expect_raises(ArgumentError) { JoobQUI::Boot.retry("a spec", 5.seconds, 1.millisecond) { raise ArgumentError.new("a bug") } }
  end
end

describe "secret-looking names" do
  it "are one list for payloads, events and schedule arguments" do
    %w[password pwd dsn bearer auth api-key private_key Authorization cookie].each { |name| JoobQUI::Api::JobPayload.secret_key?(name).should be_true }
    JoobQUI::Api::JobPayload.secret_key?("queue").should be_false
  end
end
